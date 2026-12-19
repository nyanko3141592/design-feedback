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
  @Published var timeline: [TimelineItem] = []
  @Published var roots: [URL] = []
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
        roots = [URL.documentsDirectory.appending(path: "exchange")]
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
      if failed { issues.append("共有先を再登録してください。") }
      for root in roots {
        do {
          let result = try await exchange.scan(root)
          if result.skipped > 0 { issues.append("読み込み待ちの投稿・返信が \(result.skipped) 件あります。") }
          for turn in result.turns where seen.insert(turn.id).inserted { next.append(turn) }
        } catch {
          issues.append(root.lastPathComponent + " に接続できません。接続を確認して再読み込みしてください。")
          for turn in turns where turn.root == root && seen.insert(turn.id).inserted {
            next.append(turn)
          }
        }
      }
      turns = next.sorted { $0.post.created > $1.post.created }
      timeline = TimelineItem.history(turns)
      notice = issues.isEmpty ? nil : issues.joined(separator: "\n")
    } while pending
  }
}

struct Conversations: View {
  @StateObject private var inbox = Inbox()
  @Environment(\.scenePhase) private var phase
  @State private var selection: String?
  @State private var editor: Picture?
  @State private var sent: String?
  @State private var returnTo: String?
  @State private var picking = false
  @State private var settings = false
  private var threads: [TimelineItem] {
    var keys = Set<String>()
    return inbox.timeline.reversed().filter { keys.insert($0.turn.post.project.id).inserted }
  }
  var body: some View {
    NavigationSplitView {
      List(selection: $selection) {
        if let notice = inbox.notice { Text(notice).foregroundStyle(.orange).font(.callout) }
        ForEach(threads, id: \.turn.post.project.id) { item in
          let turn = item.turn
          VStack(alignment: .leading, spacing: 6) {
            Text(turn.post.project.name).font(.headline)
            Text(item.preview).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
          }.padding(.vertical, 6).tag(turn.post.project.id)
        }
        if threads.isEmpty {
          Button("交換フォルダを追加", systemImage: "folder.badge.plus") { picking = true }
        }
      }
      .navigationTitle("会話")
      .refreshable { await inbox.refresh() }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Menu {
            Button("交換フォルダを追加", systemImage: "folder.badge.plus") { picking = true }
            Button("接続先を管理", systemImage: "externaldrive") { settings = true }
          } label: {
            Label("接続先", systemImage: "folder")
          }
        }
        ToolbarItem {
          Button("再読み込み", systemImage: "arrow.clockwise") { Task { await inbox.refresh() } }
            .disabled(inbox.scanning)
        }
      }
    } detail: {
      if let selected = threads.first(where: { $0.turn.post.project.id == selection })
        ?? threads.first
      {
        let current = selected.turn
        let items = inbox.timeline.filter { $0.turn.post.project.id == current.post.project.id }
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
        .id(current.post.project.id)
        .onChange(of: current.post.project.id, initial: true) { _, id in
          selection = id
          returnTo = nil
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(current.post.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await inbox.refresh() }
      } else {
        ContentUnavailableView {
          Label("画像で会話に参加する", systemImage: "pencil.and.scribble")
        } description: {
          Text(
            inbox.notice
              ?? (inbox.roots.isEmpty
                ? "Mac の共有先に接続し、exchange フォルダを選んでください。" : "エージェントの発言がここに並びます。画像を開いて描き込めます。")
          )
        } actions: {
          Button(inbox.roots.isEmpty ? "フォルダを選ぶ" : "再読み込み") {
            if inbox.roots.isEmpty { picking = true } else { Task { await inbox.refresh() } }
          }.buttonStyle(.borderedProminent)
        }
      }
    }
    .tint(.indigo)
    .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
      do {
        let url = try result.get()
        inbox.configure(inbox.roots.filter { $0 != url } + [url])
      } catch { inbox.notice = error.localizedDescription }
    }
    .sheet(isPresented: $settings) {
      NavigationStack {
        List {
          ForEach(inbox.roots, id: \.self) { url in
            VStack(alignment: .leading) {
              Text(url.lastPathComponent)
              Text(url.path).font(.caption).foregroundStyle(.secondary)
            }
          }.onDelete { offsets in
            var roots = inbox.roots
            roots.remove(atOffsets: offsets)
            inbox.configure(roots)
          }
        }.navigationTitle("接続先").toolbar { Button("完了") { settings = false } }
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
    .task(id: item.id + item.turn.replyVersion) {
      do {
        if item.message == nil || item.message?.files["ink.png"] != nil {
          image = UIImage(data: try await exchange.thumbnail(item))
          failed = image == nil
        }
        if item.message != nil {
          let details = try await exchange.summary(item)
          note = details.text
          hasAudio = details.audio
        } else {
          note = ""
          hasAudio = false
        }
      } catch { failed = true }
    }
  }
}
