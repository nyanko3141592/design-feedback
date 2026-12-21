import SwiftUI

struct BoardHistory: View {
  let items: [TimelineItem]
  let exchange: Exchange
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let posts = items.filter { $0.message == nil }.reversed()
    let pictures = BoardLayout.pictures(items)
    let layout = BoardLayout(pictures)
    let labels = Dictionary(
      uniqueKeysWithValues: zip(pictures, layout.slots).map { ($0.0.id, $0.1.title) })
    NavigationStack {
      List {
        ForEach(posts) { event in
          let turn = event.turn
          NavigationLink {
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 18) {
                Text(turn.post.message).font(.title3)
                ForEach(turn.post.images) { screen in
                  let picture = Picture(turn: turn, screen: screen)
                  Text(screen.caption + "  ·  " + (labels[picture.id] ?? turn.post.round)).font(
                    .caption.weight(.semibold))
                  PreviewTile(item: picture, exchange: exchange)
                  ForEach(turn.messages.filter { $0.screen == screen.id }) { reply in
                    Label("返信", systemImage: "arrowshape.turn.up.left").font(.caption)
                    PreviewTile(
                      item: Picture(turn: turn, screen: screen, message: reply), exchange: exchange)
                  }
                }
              }.padding()
            }.navigationTitle(turn.post.round).navigationBarTitleDisplayMode(.inline)
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              Text(turn.post.round + "  ·  " + turn.post.message).lineLimit(2)
              Text(
                String(turn.post.images.count) + " 枚  ·  " + String(turn.messages.count) + " 件の返信"
              ).font(.caption).foregroundStyle(.secondary)
            }
          }.accessibilityIdentifier("history-" + turn.post.round)
        }
      }.navigationTitle("版履歴").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
    }
  }
}
