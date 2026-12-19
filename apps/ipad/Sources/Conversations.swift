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
  @Published var turns: [Turn] = []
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
          if result.skipped > 0 { issues.append("読み込み待ちの投稿が \(result.skipped) 件あります。") }
          for turn in result.turns where seen.insert(turn.id).inserted { next.append(turn) }
        } catch {
          issues.append(root.lastPathComponent + " に接続できません。接続を確認して再読み込みしてください。")
          for turn in turns where turn.root == root && seen.insert(turn.id).inserted {
            next.append(turn)
          }
        }
      }
      turns = next.sorted { $0.post.created > $1.post.created }
      notice = issues.isEmpty ? nil : issues.joined(separator: "\n")
    } while pending
  }
}

struct Conversations: View {
  @StateObject private var inbox = Inbox()
  @Environment(\.scenePhase) private var phase
  @State private var selection: String?
  @State private var editor: Picture?
  @State private var picking = false
  @State private var settings = false
  private var threads: [Turn] {
    var keys = Set<String>()
    return inbox.turns.filter { keys.insert($0.post.thread).inserted }
  }
  private var projectIDs: [String] {
    var keys = Set<String>()
    return threads.compactMap {
      keys.insert($0.post.project.id).inserted ? $0.post.project.id : nil
    }
  }
  var body: some View {
    NavigationSplitView {
      List(selection: $selection) {
        if let notice = inbox.notice { Text(notice).foregroundStyle(.orange).font(.callout) }
        ForEach(projectIDs, id: \.self) { project in
          let projectThreads = threads.filter { $0.post.project.id == project }
          Section(projectThreads.first?.post.project.name ?? "") {
            ForEach(projectThreads) { turn in
              let count = inbox.turns.filter { $0.post.thread == turn.post.thread && $0.unread }
                .count
              VStack(alignment: .leading, spacing: 5) {
                Text(turn.post.title).font(.headline)
                Text(turn.post.message).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
              }.padding(.vertical, 6).badge(count).tag(turn.post.thread)
            }
          }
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
      if let current = threads.first(where: { $0.post.thread == selection }) ?? threads.first {
        let items = inbox.turns.filter { $0.post.thread == current.post.thread }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 32) {
            ForEach(items.reversed()) { turn in
              TurnCard(turn: turn, exchange: inbox.exchange) { editor = $0 }
            }
          }.padding(28)
        }
        .defaultScrollAnchor(items.count == 1 ? .top : .bottom)
        .id(current.post.thread)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(current.post.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await inbox.refresh() }
      } else {
        ContentUnavailableView {
          Label("画面に、直接ひとこと。", systemImage: "pencil.and.scribble")
        } description: {
          Text(
            inbox.notice
              ?? (inbox.roots.isEmpty ? "Mac の共有先に接続し、exchange フォルダを選んでください。" : "新しい投稿が届くとここに並びます。")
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
      Editor(item: item, exchange: inbox.exchange)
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
        Text(turn.post.round).font(.headline.monospacedDigit())
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(
          turn.post.created)
        {
          Text(date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
            .font(.subheadline)
        }
        Spacer()
        if turn.unread {
          Text("新着").foregroundStyle(.indigo).bold()
        } else if !turn.replies.isEmpty {
          Label("返信済み", systemImage: "pencil.line").foregroundStyle(.secondary)
        } else {
          Text("見た").foregroundStyle(.secondary)
        }
      }
      Text(turn.post.message).font(.title3)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(turn.post.images) { screen in
            let item = Picture(turn: turn, screen: screen)
            Button {
              open(item)
            } label: {
              PreviewTile(item: item, exchange: exchange)
            }.buttonStyle(.plain).accessibilityIdentifier(
              "post-" + turn.post.round + "-" + screen.id)
          }
        }
      }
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
      HStack {
        Text(item.screen.caption).font(.headline).lineLimit(1)
        Spacer()
        if item.turn.replies.contains(item.screen.id) {
          Image(systemName: "pencil.circle.fill").foregroundStyle(.indigo)
        } else {
          Text(item.screen.change).font(.caption).foregroundStyle(.secondary)
        }
      }.frame(width: 220)
      if !note.isEmpty {
        Text(note).font(.callout).lineLimit(3).multilineTextAlignment(.leading)
          .frame(width: 200, alignment: .leading).padding(10).background(
            .indigo.opacity(0.1), in: .rect(cornerRadius: 12))
      }
      if hasAudio { Label("音声メモ", systemImage: "waveform").font(.caption).foregroundStyle(.indigo) }
    }
    .task(id: item.id + item.turn.replyVersion) {
      do {
        image = UIImage(data: try await exchange.thumbnail(item))
        failed = image == nil
        if item.turn.replies.contains(item.screen.id) {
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
