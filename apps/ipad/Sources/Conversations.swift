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
  @Published var threads: [String: [Conversation]] = [:]
  private var locations: [String: URL] = [:]
  private var starts: [String: [Opening]] = [:]
  func create(_ start: Opening) async throws {
    guard let root = locations[start.project] else { throw ExchangeError.unavailable }
    _ = try await exchange.openings(root, add: start)
    await refresh()
  }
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
    threads = [:]
    starts = [:]
    locations = [:]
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
      var paths: [String: URL] = [:]
      var requests = starts
      for (root, project) in endpoints {
        if let project { paths[project.id] = root }
        do {
          let result = try await exchange.scan(root)
          let ids = Set(result.turns.map { $0.post.project.id }).union(
            [project?.id].compactMap { $0 })
          do {
            let entries = try await exchange.openings(root)
            for id in ids {
              paths[id] = root
              requests[id] = entries.filter { $0.project == id && $0.valid }
            }
          } catch { issues.append("新しい話題を更新できません。") }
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
      turns = Turn.completed(next).sorted { $0.post.created > $1.post.created }
      let histories = Dictionary(grouping: turns, by: { $0.post.project.id }).mapValues(
        TimelineItem.history)
      if catalog.isEmpty {
        var ids = Set<String>()
        catalog = turns.compactMap {
          ids.insert($0.post.project.id).inserted ? $0.post.project : nil
        }
      }
      locations = paths
      starts = requests
      threads = Dictionary(
        uniqueKeysWithValues: catalog.map {
          (
            $0.id,
            Conversation.grouped($0, items: histories[$0.id] ?? [], starts: requests[$0.id] ?? [])
          )
        })
      projects = catalog
      notice = issues.isEmpty ? nil : issues.joined(separator: "\n")
    } while pending
  }
}

struct Conversations: View {
  @StateObject private var inbox = Inbox()
  @StateObject private var boards = BoardShelf()
  @State private var timelineOpen = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.colorScheme) private var appearance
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
  private func threadDetail(_ thread: Conversation) -> some View {
    let items = thread.items
    if let current = items.last?.turn {
      let boardKey = current.root.absoluteString + "/" + current.post.thread
      BoardView(
        session: boards.session(for: boardKey), items: items, exchange: inbox.exchange,
        sidebar: $sidebar, timelineOpen: $timelineOpen
      ) { await inbox.refresh() }
      .toolbar(.hidden, for: .navigationBar)
      .overlay(alignment: .trailing) {
        GeometryReader { area in
          if timelineOpen {
            timeline(items)
              .frame(
                width: min(
                  typeSize.isAccessibilitySize ? 480 : 368, max(260, area.size.width * 0.56),
                  area.size.width - 26)
              )
              .frame(maxHeight: .infinity)
              .background(Color(uiColor: .systemGroupedBackground))
              .overlay(alignment: .leading) { Divider() }
              .shadow(color: .black.opacity(0.09), radius: 8, x: -3)
              .frame(maxWidth: .infinity, alignment: .trailing)
              .transition(reduceMotion ? .opacity : .move(edge: .trailing))
          }
        }.padding(.top, 54).clipped()
      }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: timelineOpen)
      .id(boardKey)
      .onChange(of: current.post.thread, initial: true) { _, id in
        timelineOpen = false
        sent = nil
        returnTo = nil
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle(thread.title)
      .navigationBarTitleDisplayMode(.inline)
    } else {
      ContentUnavailableView(
        "会話を作成しました", systemImage: "bubble.left.and.bubble.right",
        description: Text(inbox.notice ?? "エージェントがこの話題に投稿すると、ここにボードが開きます。")
      )
      .navigationTitle(thread.title)
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  private func timeline(_ items: [TimelineItem]) -> some View {
    ScrollViewReader { proxy in
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          Text("会話").font(.headline)
          Spacer(minLength: 0)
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

          Button("閉じる", systemImage: "xmark") { timelineOpen = false }
            .accessibilityIdentifier("timeline-close")
        }.labelStyle(.iconOnly).buttonStyle(MapButtonStyle()).padding(.leading, 16).padding(
          .trailing, 4
        )
        .contentShape(Rectangle())
        .gesture(DragGesture().onEnded { if $0.translation.width > 40 { timelineOpen = false } })
        Divider()
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 24) {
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
          }.padding(16)
        }
        .defaultScrollAnchor(items.count == 1 ? .top : .bottom)

        .refreshable { await inbox.refresh() }
        .onChange(of: items.map(\.id)) { _, ids in
          if let sent, ids.contains(sent) {
            withAnimation { proxy.scrollTo(sent, anchor: .bottom) }
            returnTo = nil
            self.sent = nil
          }
        }

      }
      .overlay(alignment: .leading) {
        Color.clear.frame(width: 14).contentShape(Rectangle())
          .gesture(DragGesture().onEnded { if $0.translation.width > 40 { timelineOpen = false } })
      }
    }
  }

  @State private var selected: String?
  @State private var sidebar = true
  @State private var composing: Post.Project?
  @State private var read: [String: [String]] =
    UserDefaults.standard.dictionary(forKey: "readReplies") as? [String: [String]] ?? [:]
  private var active: Conversation? {
    guard let selected else {
      return inbox.threads.values.joined().filter { !$0.items.isEmpty }.max {
        $0.created < $1.created
      }
    }
    return inbox.threads.values.joined().first {
      $0.id == selected
        || ($0.opening != nil && $0.project.id + "/" + $0.opening!.target == selected)
    }
  }
  private func select(_ row: Conversation) {
    selected = row.id
    timelineOpen = false
    sent = nil
    returnTo = nil
    markRead(row)
  }
  private func markRead(_ row: Conversation) {
    read[row.id] = row.replyIDs
    UserDefaults.standard.set(read, forKey: "readReplies")
  }
  private func list() -> some View {
    let currentID = active?.id
    return
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          HStack {
            Text("会話").font(.largeTitle.bold())
            Spacer()
            Menu {
              Button("再読み込み", systemImage: "arrow.clockwise") { Task { await inbox.refresh() } }
                .disabled(inbox.scanning)
              Button("接続設定", systemImage: "gearshape") { editConnection() }
            } label: {
              Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }.accessibilityLabel("その他")
          }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(.leading, 12)
          if let notice = inbox.notice {
            Label(notice, systemImage: "wifi.exclamationmark").foregroundStyle(.orange).padding()
          }
          ForEach(inbox.projects) { project in
            HStack {
              Label(project.name, systemImage: "folder").font(.subheadline.bold()).foregroundStyle(
                .secondary)
              Spacer()
              Button {
                composing = project
              } label: {
                Image(systemName: "square.and.pencil").frame(minWidth: 44, minHeight: 44)
                  .contentShape(Rectangle())
              }
              .accessibilityLabel(project.name + " に新しい会話").accessibilityIdentifier(
                "new-" + project.name)
            }.padding(.leading, 12).padding(.top, 8)
            ForEach(inbox.threads[project.id] ?? []) { row in
              Button {
                select(row)
                sidebar = false
              } label: {
                ThreadRow(
                  thread: row, selected: currentID == row.id,
                  unread: !Set(row.replyIDs).isSubset(of: read[row.id] ?? []))
              }.buttonStyle(.plain).accessibilityIdentifier(
                "thread-" + project.name + "-" + row.branch + "-"
                  + String(row.id.split(separator: "/").last!.dropLast(row.items.isEmpty ? 0 : 13)))
            }
          }
          if inbox.projects.isEmpty && inbox.scanning { ProgressView().padding() }
        }.padding(12)
      }.tint(appearance == .dark ? Color(red: 0.72, green: 0.75, blue: 1) : .indigo)
      .refreshable { await inbox.refresh() }.background(
        Color(uiColor: .secondarySystemGroupedBackground))
  }
  var body: some View {
    GeometryReader { size in
      let compact = size.size.width < 710
      HStack(spacing: 0) {
        if sidebar {
          list().frame(
            width: compact
              ? size.size.width
              : (typeSize.isAccessibilitySize
                ? min(500, size.size.width * 0.5) : min(350, size.size.width * 0.38)))
          Divider()
        }
        if !compact || !sidebar {
          NavigationStack {
            Group {
              if let active {
                threadDetail(active)
                  .onChange(of: active.id, initial: true) { _, id in
                    if !compact || selected != nil { selected = id }
                  }
                  .onChange(of: active.replyIDs) { _, _ in markRead(active) }
              } else {
                ContentUnavailableView(
                  inbox.projects.isEmpty ? "接続先を確認してください" : "会話を選んでください",
                  systemImage: "rectangle.on.rectangle.angled",
                  description: Text("サイドバーから会話を開くと、画像にそのまま書き込めます。"))
              }
            }.toolbar {
              ToolbarItem(placement: .topBarLeading) {
                Button("サイドバー", systemImage: "sidebar.left") { sidebar.toggle() }
                  .accessibilityIdentifier("sidebar-toggle")
              }
            }
          }.frame(maxWidth: .infinity)
        }
      }.onChange(of: selected) { _, id in if compact && id != nil { sidebar = false } }
        .onChange(of: compact) { _, small in if small && selected != nil { sidebar = false } }
    }
    .sheet(item: $composing) { project in
      StartThread(project: project) { start in
        try await inbox.create(start)
        sidebar = false
        selected = start.project + "/" + start.target
        timelineOpen = false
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
      if item.message?.map?.kind == "overview" {
        HistoryImage(item: item, exchange: inbox.exchange)
      } else {
        Editor(item: item, exchange: inbox.exchange) { sent = item.turn.id + "/" + $0 }
      }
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
        if !turn.post.title.isEmpty && turn.post.title != "default" {
          Text(turn.post.title).lineLimit(1).foregroundStyle(.secondary)
        }
      }
      Label(turn.post.projectLabel, systemImage: "arrow.triangle.branch")
        .font(.subheadline.weight(.medium)).foregroundStyle(.indigo).textSelection(.enabled)
      if !turn.post.message.isEmpty {
        Text(turn.post.message).font(.title3).accessibilityIdentifier(
          "post-message-" + (turn.post.branch ?? ""))
      }
      if !turn.post.images.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: 12) {
            ForEach(turn.post.images) { screen in
              let item = Picture(turn: turn, screen: screen)
              Button {
                open(item)
              } label: {
                PreviewTile(
                  item: item, exchange: exchange, panelWidth: turn.post.images.count > 1 ? 152 : 200
                )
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
          PreviewTile(item: item, exchange: exchange, panelWidth: 200)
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
  // Only timeline previews adapt. The read-only history keeps its existing sizing.
  var panelWidth: CGFloat? = nil
  private var tileWidth: CGFloat { panelWidth ?? 220 }
  private var tileHeight: CGFloat {
    guard let width = panelWidth else { return 384 }
    let ratio = CGFloat(item.screen.height) / CGFloat(max(1, item.screen.width))
    return min(width * 1.55, max(88, (width - 16) * ratio + 16))
  }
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
        }.frame(width: tileWidth, height: tileHeight)
      }
      HStack {
        Text(item.message?.map?.kind == "overview" ? "マップ全体図" : item.screen.caption).font(.headline)
          .lineLimit(panelWidth == nil ? 1 : 2)
        Spacer()
        if item.message != nil {
          Image(systemName: "pencil.circle.fill").foregroundStyle(.indigo)
        } else {
          Text(item.screen.change).font(.caption).foregroundStyle(.secondary).fixedSize()
        }
      }.frame(width: tileWidth)
      if !note.isEmpty {
        Text(note).font(.callout).multilineTextAlignment(.leading)
          .frame(width: tileWidth - 20, alignment: .leading).padding(10).background(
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
          note =
            details.text.hasPrefix("DFMAP1 ")
            ? details.text.split(separator: "\n").dropFirst().joined(separator: "\n") : details.text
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
