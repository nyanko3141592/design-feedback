import SwiftUI

struct ProjectTile: View {
  let project: Post.Project
  let items: [TimelineItem]
  let exchange: Exchange

  private var pictures: [Picture] {
    items.reversed().filter { $0.message == nil }.flatMap { event in
      event.turn.post.images.map { Picture(turn: event.turn, screen: $0) }
    }
  }

  var body: some View {
    let cards = pictures
    let branches = Set(items.compactMap { $0.turn.post.branch }.filter { !$0.isEmpty }).sorted()
    HStack(spacing: 22) {
      ZStack {
        RoundedRectangle(cornerRadius: 15).fill(.indigo.opacity(0.08))
        if cards.isEmpty {
          Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.indigo)
        }
        ForEach(Array(cards.prefix(2).enumerated().reversed()), id: \.element.id) { offset, item in
          ProjectCover(picture: item, exchange: exchange)
            .rotationEffect(.degrees(cards.count == 1 ? 0 : offset == 0 ? 5 : -7))
            .offset(x: cards.count == 1 ? 0 : offset == 0 ? 17 : -17)
        }
      }.frame(width: 138, height: 144)
      VStack(alignment: .leading, spacing: 10) {
        Text(project.name).font(.title2.bold()).lineLimit(2)
        if !branches.isEmpty {
          Label(branches.joined(separator: "   ·   "), systemImage: "arrow.triangle.branch")
            .font(.subheadline.weight(.medium)).foregroundStyle(.indigo).lineLimit(2)
        }
        Text(items.last?.preview ?? "まだ投稿がありません").foregroundStyle(.secondary).lineLimit(2)
        Text(
          String(cards.count) + " 枚の画像  ·  " + String(items.filter { $0.message != nil }.count)
            + " 件の返信"
        )
        .font(.footnote).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      Image(systemName: "chevron.right").font(.headline).foregroundStyle(.tertiary)
    }.padding(18).background(
      Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22)
    )
    .contentShape(Rectangle())
  }
}

private struct ProjectCover: View {
  let picture: Picture
  let exchange: Exchange
  @State private var image: UIImage?
  var body: some View {
    Group {
      if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
    }.frame(width: 66, height: 104).background(.white).clipShape(.rect(cornerRadius: 6))
      .shadow(color: .black.opacity(0.15), radius: 5, y: 3)
      .task(id: picture.id) {
        guard let preview = try? await exchange.thumbnail(picture), !Task.isCancelled else {
          return
        }
        image = UIImage(cgImage: preview)
      }.onDisappear { image = nil }
  }
}
