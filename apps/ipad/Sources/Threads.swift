import SwiftUI

struct Opening: Codable {
  let project, target, title, created: String
  var valid: Bool {
    target.range(of: #"^ipad-[0-9a-f]{32}$"#, options: .regularExpression) != nil && !title.isEmpty
      && title.utf8.count <= 512 && title.rangeOfCharacter(from: .controlCharacters) == nil
  }
}

struct Conversation: Identifiable {
  let id, title, branch, created: String
  let project: Post.Project
  let items: [TimelineItem]
  let opening: Opening?
  var replyIDs: [String] { items.compactMap { $0.message == nil ? nil : $0.id } }
  var preview: String { items.last?.preview ?? "最初の投稿を待っています" }

  static func grouped(_ project: Post.Project, items: [TimelineItem], starts: [Opening]) -> [Self] {
    var topics = Dictionary(grouping: starts.filter { $0.project == project.id }, by: \.target)
      .compactMapValues(\.first)
    var rows: [Self] = []
    for (id, events) in Dictionary(
      grouping: items.filter { $0.turn.post.project.id == project.id }, by: { $0.turn.post.thread })
    {
      guard let last = events.last, let first = events.first?.turn.post else { continue }
      guard let post = events.last(where: { $0.message == nil })?.turn.post else { continue }
      let target = String(post.session.dropLast(13))
      let start = topics.removeValue(forKey: target)
      let fallback = first.images.first?.caption ?? first.message
      let title =
        post.title == "default" || post.title == "demo" || post.title.isEmpty
        ? fallback : post.title
      rows.append(
        Self(
          id: id, title: start?.title ?? (title.isEmpty ? target : title),
          branch: post.branch ?? "", created: last.created, project: project, items: events,
          opening: start))
    }
    for o in topics.values {
      rows.append(
        Self(
          id: project.id + "/" + o.target, title: o.title, branch: "", created: o.created,
          project: project, items: [], opening: o))
    }
    return rows.sorted { $0.created == $1.created ? $0.id < $1.id : $0.created > $1.created }
  }
}

struct ThreadRow: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.colorScheme) private var scheme
  let thread: Conversation
  let selected, unread: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .firstTextBaseline) {
        Text(thread.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        Spacer(minLength: 2)
        if unread {
          Text("新着").font(.caption2.bold()).padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(.white).background(
              Color(red: 0.31, green: 0.25, blue: 0.84), in: Capsule()
            ).fixedSize()
        }
      }
      Label(
        thread.project.name + " / "
          + (thread.branch.isEmpty ? (thread.items.isEmpty ? "未指定" : "ブランチなし") : thread.branch),
        systemImage: "arrow.triangle.branch"
      )
      .font(.caption.weight(.medium))
      .foregroundStyle(
        scheme == .dark
          ? Color(red: 0.72, green: 0.75, blue: 1) : Color(red: 0.27, green: 0.22, blue: 0.73)
      )
      .lineLimit(typeSize.isAccessibilitySize ? nil : 2).fixedSize(
        horizontal: false, vertical: true)
      Text(thread.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
    }.multilineTextAlignment(.leading).padding(12).frame(
      maxWidth: .infinity, minHeight: 44, alignment: .leading
    )
    .background(selected ? Color.indigo.opacity(0.13) : Color.clear, in: .rect(cornerRadius: 14))
    .contentShape(Rectangle())
  }
}

struct StartThread: View {
  let project: Post.Project
  let submit: (Opening) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var title = ""
  @State private var errorText: String?
  @State private var busy = false
  @State private var retry: Opening?
  private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Label(project.name, systemImage: "folder")
          TextField("会話のタイトル", text: $title).accessibilityIdentifier("thread-title")
        } footer: {
          Text("Mac 側で次に pull すると、この話題が届きます。最初の投稿でブランチが決まります。")
        }
        if let errorText { Text(errorText).foregroundStyle(.red) }
      }.disabled(busy)
        .navigationTitle("新しい会話")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("キャンセル") { dismiss() }.disabled(busy)
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("作成") {
              busy = true
              let start =
                retry?.title == clean
                ? retry!
                : Opening(
                  project: project.id,
                  target: "ipad-"
                    + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""),
                  title: clean,
                  created: Date().ISO8601Format(
                    Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
              retry = start
              Task {
                defer { busy = false }
                do {
                  try await submit(start)
                  dismiss()
                } catch { errorText = error.localizedDescription }
              }
            }.disabled(busy || clean.isEmpty || clean.utf8.count > 512).accessibilityIdentifier(
              "create-thread")
          }
        }
    }.presentationDetents([.medium]).interactiveDismissDisabled(busy)
  }
}
