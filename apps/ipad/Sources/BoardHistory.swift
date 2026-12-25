import SwiftUI

struct BoardHistory: View {
  let items: [TimelineItem]
  let exchange: Exchange
  @Environment(\.dismiss) private var dismiss
  @State private var versions = false
  @State private var enlarged: Picture?
  var body: some View {
    let history = BoardLayout.history(items)
    let groups = Dictionary(grouping: history, by: { $0.screen.id })
    NavigationStack {
      List {
        Picker("表示", selection: $versions) {
          Text("投稿回").tag(false)
          Text("画像の版").tag(true)
        }.pickerStyle(.segmented)
        if versions {
          ForEach(groups.keys.sorted(), id: \.self) { key in
            let entries = groups[key] ?? []
            Section(entries.last?.screen.caption ?? key) {
              ForEach(
                entries.filter { $0.screen.versionID == $0.turn.post.round + "/" + key }.reversed()
              ) { picture in
                let matching = entries.filter { $0.screen.versionID == picture.screen.versionID }
                NavigationLink {
                  detail(matching, title: label(picture))
                } label: {
                  VStack(alignment: .leading) {
                    Text(label(picture))
                    if let parent = picture.screen.parentVersionID {
                      Text("差し替え元 · " + parent).font(.caption).foregroundStyle(.secondary)
                    }
                  }
                }
              }
            }
          }
        } else {
          ForEach(items.filter { $0.message == nil }.reversed()) { event in
            let turn = event.turn
            NavigationLink {
              detail(
                history.filter { $0.turn.id == turn.id }, title: turn.post.round,
                message: turn.post.message)
            } label: {
              VStack(alignment: .leading, spacing: 5) {
                Text(turn.post.round + "  ·  " + turn.post.message).lineLimit(2)
                Text(
                  String(turn.post.images.count) + " 枚  ·  " + String(turn.messages.count) + " 件の返信"
                ).font(.caption).foregroundStyle(.secondary)
              }
            }.accessibilityIdentifier("history-" + turn.post.round)
          }
        }
      }.navigationTitle("版履歴").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
    }
  }
  private func label(_ p: Picture) -> String {
    "v" + String(p.screen.revision ?? 1) + " · " + p.turn.post.round
  }
  private func detail(_ pictures: [Picture], title: String, message: String = "") -> some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 16) {
        if !message.isEmpty { Text(message).font(.title3) }
        ForEach(pictures) { picture in
          Text(picture.screen.caption + " · " + label(picture)).font(.caption.bold())
          Button {
            enlarged = picture
          } label: {
            PreviewTile(item: picture, exchange: exchange)
          }.buttonStyle(.plain)
          ForEach(picture.turn.messages.filter { $0.screen == picture.screen.id }) { reply in
            Label("返信", systemImage: "arrowshape.turn.up.left").font(.caption)
            let item = Picture(turn: picture.turn, screen: picture.screen, message: reply)
            Button {
              enlarged = item
            } label: {
              PreviewTile(item: item, exchange: exchange)
            }.buttonStyle(.plain)
          }
        }
      }.padding()
    }.fullScreenCover(item: $enlarged) { HistoryImage(item: $0, exchange: exchange) }
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
  }
}

struct HistoryImage: View {
  let item: Picture
  let exchange: Exchange
  @Environment(\.dismiss) private var dismiss
  @State private var image: UIImage?
  @State private var failed = false
  @State private var zoom: CGFloat = 1
  var body: some View {
    NavigationStack {
      GeometryReader { proxy in
        ScrollView([.horizontal, .vertical]) {
          if let image {
            Image(uiImage: image).resizable().scaledToFit()
              .frame(width: proxy.size.width * zoom, height: proxy.size.height * zoom)
              .onTapGesture(count: 2) { zoom = zoom == 1 ? 3 : 1 }
          } else if failed {
            Text("画像を読み込めませんでした")
          } else {
            ProgressView()
          }
        }
      }.navigationTitle(item.message?.map?.kind == "overview" ? "マップ全体図" : item.screen.caption)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          Button(zoom == 1 ? "拡大" : "全体を表示") { zoom = zoom == 1 ? 3 : 1 }
          Button("閉じる") { dismiss() }
        }
    }.task {
      do {
        let data = try await exchange.open(item)
        image = UIImage(data: data.annotation ?? data.original)
        failed = image == nil
      } catch { failed = true }
    }
  }
}
