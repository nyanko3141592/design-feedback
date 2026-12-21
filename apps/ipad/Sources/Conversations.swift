import SwiftUI
import UniformTypeIdentifiers

@main
struct DesignFeedbackApp: App {
  var body: some Scene {
    WindowGroup { Conversations() }
  }
}

@MainActor
final class Inbox: ObservableObject {
  let exchange = Exchange()
  private var turns: [Turn] = []
  @Published var projects: [Post.Project] = []
  @Published var histories: [String: [TimelineItem]] = [:]
  @Published var roots: [URL] = []
  @Published var server: String =
    UserDefaults.standard.string(forKey: "syncServer") ?? SyncClient.defaultURL
  @Published var useFolders = UserDefaults.standard.bool(forKey: "useFolders")
  var sources: [URL] { useFolders ? roots : [SyncClient.endpoint(server)].compactMap { $0 } }
  func connect(_ url: String, folders: Bool) {
    useFolders = folders
    server = url.trimmingCharacters(in: .whitespacesAndNewlines)
    UserDefaults.standard.set(useFolders, forKey: "useFolders")
    UserDefaults.standard.set(server, forKey: "syncServer")
    turns = []
    projects = []
    histories = [:]
    Task { await refresh() }
  }
  @Published var notice: String?
  @Published var scanning = false
  private let key = "exchangeRoots"
  private var failed = false
  private var pending = false

  init() {
    for data in UserDefaults.standard.array(forKey: key) as? [Data] ?? [] {
      var stale = false
      do {
        let url = try URL(
          resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        roots.append(url)
      } catch { failed = true }
    }
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("--local-demo") {
        useFolders = true
        roots = [URL.documentsDirectory.appending(path: "exchange")]
        let studio = URL.documentsDirectory.appending(path: "studio")
        if FileManager.default.fileExists(atPath: studio.path) { roots.append(studio) }
        let marker = URL.documentsDirectory.appending(path: "demo-port")
        if let raw = try? String(contentsOf: marker, encoding: .utf8), let port = UInt16(raw) {
          useFolders = false
          server = "http://127.0.0.1:" + String(port)
        }
      }
    #endif
  }

  func configure(_ urls: [URL]) {
    do {
      let bookmarks = try urls.map { url in
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try url.bookmarkData(
          options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      }
      UserDefaults.standard.set(bookmarks, forKey: key)
      roots = urls
      failed = false
      Task { await refresh() }
    } catch { notice = error.localizedDescription }
  }

  func refresh() async {
    guard !scanning else {
      pending = true
      return
    }
    scanning = true
    defer { scanning = false }
    repeat {
      pending = false
      var seen = Set<String>()
      var next: [Turn] = []
      var issues: [String] = []
      if useFolders && failed { issues.append("共有先を再登録してください。") }
      if !useFolders && sources.isEmpty { issues.append("接続設定で Mac の MagicDNS URL を入力してください。") }
      let current = sources
      var catalog: [Post.Project] = []
      var endpoints: [(URL, Post.Project?)] = []
      for root in current {
        do {
          if !root.isFileURL, let entries = try await SyncClient.projects(root) {
            catalog = entries
            endpoints = entries.map {
              (root.appending(path: "projects").appending(component: $0.id), $0)
            }
          } else {
            endpoints.append((root, nil))
          }
        } catch {
          if current == sources { notice = "プロジェクト一覧を更新できません。接続設定を確認してください。" }
          continue
        }
      }
      if !current.isEmpty && endpoints.isEmpty && catalog.isEmpty { continue }
      for (root, project) in endpoints {
        do {
          let result = try await exchange.scan(root)
          if result.skipped > 0 { issues.append("読み込み待ちの投稿・返信が \(result.skipped) 件あります。") }
          for turn in result.turns {
            guard project == nil || project?.id == turn.post.project.id else {
              throw ExchangeError.conflict
            }
          }
          for turn in result.turns where seen.insert(turn.id).inserted {
            var post = turn.post
            if let project { post.project = project }
            next.append(
              Turn(
                root: root, post: post, seen: turn.seen, messages: turn.messages,
                replyVersion: turn.replyVersion))
          }
        } catch {
          issues.append((project?.name ?? "接続先") + " を更新できません。 " + error.localizedDescription)
          for turn in turns where turn.root == root && seen.insert(turn.id).inserted {
            next.append(turn)
          }
        }
      }
      guard current == sources else {
        pending = true
        continue
      }
      turns = next.sorted { $0.post.created > $1.post.created }
      histories = Dictionary(grouping: turns, by: { $0.post.project.id }).mapValues(
        TimelineItem.history)
      if catalog.isEmpty {
        var ids = Set<String>()
        catalog = turns.compactMap {
          ids.insert($0.post.project.id).inserted ? $0.post.project : nil
        }
      }
      projects = catalog
      notice = issues.isEmpty ? nil : issues.joined(separator: "\n")
    } while pending
  }
}

struct Conversations: View {
  @StateObject private var inbox = Inbox()
  @StateObject private var boards = BoardShelf()
  @State private var showBoard = true
  @State private var path: [String] = []
  @State private var opened = false
  @Environment(\.scenePhase) private var phase
  @State private var editor: Picture?
  @State private var sent: String?
  @State private var returnTo: String?
  @State private var picking = false
  @State private var settings = false
  @State private var draft = ""
  @State private var folders = false
  private func editConnection() {
    draft = inbox.server
    folders = inbox.useFolders
    settings = true
  }
  @ViewBuilder
  private func projectDetail(_ id: String) -> some View {
    let items = inbox.histories[id] ?? []
    if let current = items.last?.turn {
      let boardKey = current.root.absoluteString + "/" + current.post.project.id
      VStack(spacing: 0) {
        Picker("表示", selection: $showBoard) {
          Text("ボード").tag(true)
          Text("会話").tag(false)
        }.pickerStyle(.segmented).frame(maxWidth: 280).padding(.vertical, 8)
        if showBoard {
          BoardView(
            session: boards.session(for: boardKey), items: items, exchange: inbox.exchange
          ) {
            await inbox.refresh()
          }
        } else {
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 32) {
                ForEach(items) { event in
                  if let message = event.message {
                    ReplyCard(
                      turn: event.turn, message: message, exchange: inbox.exchange,
                      showPost: {
                        returnTo = event.id
                        proxy.scrollTo(event.postID, anchor: .top)
                      }
                    ) {
                      editor = $0
                    }
                  } else {
                    TurnCard(turn: event.turn, exchange: inbox.exchange) { editor = $0 }
                  }
                }
              }.padding(28)
            }
            .defaultScrollAnchor(items.count == 1 ? .top : .bottom)
            .toolbar {
              ToolbarItemGroup(placement: .topBarTrailing) {
                if let returnTo, items.contains(where: { $0.id == returnTo }) {
                  Button("返信に戻る", systemImage: "arrow.uturn.forward") {
                    proxy.scrollTo(returnTo, anchor: .bottom)
                    self.returnTo = nil
                  }.accessibilityIdentifier("back-to-reply")
                }
                if let last = items.last, items.count > 1 {
                  Button("最新へ", systemImage: "arrow.down.to.line") {
                    proxy.scrollTo(last.id, anchor: .bottom)
                    returnTo = nil
                  }.accessibilityIdentifier("latest-message")
                }
              }
            }
            .onChange(of: items.map(\.id)) { _, ids in
              if let sent, ids.contains(sent) {
                withAnimation { proxy.scrollTo(sent, anchor: .bottom) }
                returnTo = nil
                self.sent = nil
              }
            }
          }
          .refreshable { await inbox.refresh() }
        }
      }
      .id(boardKey)
      .onChange(of: current.post.project.id, initial: true) { _, id in
        showBoard = true
        sent = nil
        returnTo = nil
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle(current.post.project.name)
      .navigationBarTitleDisplayMode(.inline)
    } else {
      ContentUnavailableView(
        "まだ投稿がありません", systemImage: "photo.on.rectangle",
        description: Text(inbox.notice ?? "画像を投稿するとボードに表示されます。")
      )
      .navigationTitle(inbox.projects.first { $0.id == id }?.name ?? "")
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  var body: some View {
    NavigationStack(path: $path) {
      ScrollView {
        LazyVStack(spacing: 18) {
          if let notice = inbox.notice {
            Label(notice, systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
          }
          ForEach(inbox.projects) { project in
            NavigationLink(value: project.id) {
              ProjectTile(
                project: project, items: inbox.histories[project.id] ?? [], exchange: inbox.exchange
              )
            }.buttonStyle(.plain).accessibilityIdentifier("project-" + project.name)
          }
        }.padding(24).frame(maxWidth: 900).frame(maxWidth: .infinity)
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .overlay {
        if inbox.projects.isEmpty {
          if inbox.scanning {
            ProgressView()
          } else {
            ContentUnavailableView {
              Label("プロジェクトがありません", systemImage: "folder")
            } description: {
              Text("Mac の接続先と登録したプロジェクトを確認してください。")
            } actions: {
              Button("接続設定") { editConnection() }.buttonStyle(.borderedProminent)
            }
          }
        }
      }
      .navigationTitle("プロジェクト")
      .refreshable { await inbox.refresh() }
      .toolbar {
        ToolbarItemGroup(placement: .topBarTrailing) {
          Button("再読み込み", systemImage: "arrow.clockwise") { Task { await inbox.refresh() } }
            .disabled(inbox.scanning)
          Button("接続設定", systemImage: "gearshape") { editConnection() }
        }
      }
      .onChange(of: inbox.projects.map(\.id)) { _, ids in
        if let id = path.first, !ids.contains(id) { path = [] }
        if !opened, !ids.isEmpty {
          opened = true
          if ids.count == 1 { path = ids }
        }
      }
      .navigationDestination(for: String.self) { projectID in
        projectDetail(projectID)
      }
    }
    .tint(.indigo)
    .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
      do {
        let url = try result.get()
        inbox.configure(inbox.roots.filter { $0 != url } + [url])
        inbox.connect(inbox.server, folders: true)
      } catch { inbox.notice = error.localizedDescription }
    }
    .sheet(isPresented: $settings) {
      NavigationStack {
        Form {
          Picker("接続方法", selection: $folders) {
            Text("Tailscale Serve").tag(false)
            Text("フォルダ").tag(true)
          }.pickerStyle(.segmented)
          if folders {
            Section("SMB・Taildrive などの代替接続") {
              ForEach(inbox.roots, id: \.self) { url in Text(url.path).font(.caption) }
                .onDelete { offsets in
                  var roots = inbox.roots
                  roots.remove(atOffsets: offsets)
                  inbox.configure(roots)
                }
              Button("交換フォルダを追加") {
                settings = false
                picking = true
              }
            }
          } else {
            Section("Mac の URL") {
              TextField("http://mac.example.ts.net:8787", text: $draft).keyboardType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
              if SyncClient.endpoint(draft) == nil {
                Text("MagicDNS の完全なホスト名とポート番号を指定してください。").foregroundStyle(.secondary)
              }
              if !SyncClient.defaultURL.isEmpty {
                Button("既定の URL に戻す") { draft = SyncClient.defaultURL }
              }
            }
          }
        }.navigationTitle("接続設定").toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { settings = false } }
          ToolbarItem(placement: .confirmationAction) {
            Button("接続") {
              inbox.connect(draft, folders: folders)
              settings = false
            }.disabled(!folders && SyncClient.endpoint(draft) == nil)
          }
        }
      }
    }
    .fullScreenCover(item: $editor, onDismiss: { Task { await inbox.refresh() } }) { item in
      Editor(item: item, exchange: inbox.exchange) { sent = item.turn.id + "/" + $0 }
    }
    .task(id: phase) {
      guard phase == .active else { return }
      while !Task.isCancelled {
        await inbox.refresh()
        do { try await Task.sleep(for: .seconds(30)) } catch { return }
      }
    }
  }
}

struct TurnCard: View {
  let turn: Turn
  let exchange: Exchange
  let open: (Picture) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(systemName: "terminal.fill").foregroundStyle(.indigo)
        Text(turn.post.speaker).font(.headline).lineLimit(1)
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(
          turn.post.created)
        {
          Text(date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
            .font(.subheadline)
        }
        Spacer()
        if turn.post.title != "default" {
          Text(turn.post.title).lineLimit(1).foregroundStyle(.secondary)
        }
      }
      Label(turn.post.projectLabel, systemImage: "arrow.triangle.branch")
        .font(.subheadline.weight(.medium)).foregroundStyle(.indigo).textSelection(.enabled)
      Text(turn.post.message).font(.title3)
      if !turn.post.images.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: 16) {
            ForEach(turn.post.images) { screen in
              let item = Picture(turn: turn, screen: screen)
              Button {
                open(item)
              } label: {
                PreviewTile(item: item, exchange: exchange)
              }.buttonStyle(.plain).accessibilityHint("画像を開き、描き込んで会話に参加します")
                .accessibilityIdentifier(
                  "post-" + turn.post.round + "-" + screen.id)
            }
          }
        }
      }
    }
  }
}

struct ReplyCard: View {
  let turn: Turn
  let message: Message
  let exchange: Exchange
  let showPost: () -> Void
  let open: (Picture) -> Void
  var body: some View {
    if let screen = turn.post.images.first(where: { $0.id == message.screen }) {
      let item = Picture(turn: turn, screen: screen, message: message)
      VStack(alignment: .trailing, spacing: 8) {
        HStack {
          Image(systemName: "pencil.line")
          Text("あなた").bold()
          if let time = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(
            message.created)
          {
            Text(time, format: .dateTime.month().day().hour().minute()).font(.subheadline)
          }
        }.foregroundStyle(.indigo)
        Label(turn.post.projectLabel, systemImage: "arrow.triangle.branch")
          .font(.subheadline.weight(.medium)).foregroundStyle(.indigo)
        Button(action: showPost) {
          Label(
            turn.post.speaker + " · " + turn.post.message, systemImage: "arrowshape.turn.up.left"
          ).lineLimit(2).font(
            .callout)
        }.accessibilityLabel("元の投稿へ、" + turn.post.message).accessibilityIdentifier(
          "source-" + message.id)
        Button {
          open(item)
        } label: {
          PreviewTile(item: item, exchange: exchange)
        }
        .buttonStyle(.plain).padding(12).background(
          .indigo.opacity(0.09), in: .rect(cornerRadius: 18)
        )
        .accessibilityIdentifier("reply-" + message.id)
      }.frame(maxWidth: .infinity, alignment: .trailing)
    }
  }
}

struct PreviewTile: View {
  let item: Picture
  let exchange: Exchange
  @State private var image: UIImage?
  @State private var failed = false
  @State private var note = ""
  @State private var hasAudio = false
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if item.message == nil || item.message?.files["ink.png"] != nil {
        ZStack {
          RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground))
          if let image {
            Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10))
              .padding(8)
          } else if failed {
            Label("開いて再試行", systemImage: "arrow.clockwise")
          } else {
            ProgressView()
          }
        }.frame(width: 220, height: 384)
      }
      HStack {
        Text(item.screen.caption).font(.headline).lineLimit(1)
        Spacer()
        if item.message != nil {
          Image(systemName: "pencil.circle.fill").foregroundStyle(.indigo)
        } else {
          Text(item.screen.change).font(.caption).foregroundStyle(.secondary)
        }
      }.frame(width: 220)
      if !note.isEmpty {
        Text(note).font(.callout).multilineTextAlignment(.leading)
          .frame(width: 200, alignment: .leading).padding(10).background(
            .indigo.opacity(0.1), in: .rect(cornerRadius: 12))
      }
      if hasAudio { Label("音声メモ", systemImage: "waveform").font(.caption).foregroundStyle(.indigo) }
    }
    .task(id: item.turn.root.absoluteString + item.id + item.turn.replyVersion) {
      do {
        if item.message == nil || item.message?.files["ink.png"] != nil {
          let preview = try await exchange.thumbnail(item)
          try Task.checkCancellation()
          image = UIImage(cgImage: preview)
          failed = false
        }
        if item.message != nil {
          let details = try await exchange.summary(item)
          note = details.text
          hasAudio = details.audio
        } else {
          note = ""
          hasAudio = false
        }
      } catch { if !Task.isCancelled { failed = true } }
    }
    .onDisappear { image = nil }
  }
}
