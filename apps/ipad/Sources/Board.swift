import PencilKit
import SwiftUI

// All geometry, including PencilKit strokes, is in unzoomed board points.
// Adjacent cells tile the paper, so even ink in the gutter has a destination.
struct BoardLayout {
  var width: CGFloat = 480
  var height: CGFloat = 720
  var center: CGPoint { CGPoint(x: width / 2, y: height / 2) }
  var panel: CGRect { CGRect(x: center.x - 240, y: center.y - 360, width: 480, height: 720) }

  func cell(_ index: Int) -> CGRect {
    CGRect(x: CGFloat(index) * width, y: 0, width: width, height: height)
  }

  func fit(_ size: CGSize, in box: CGRect) -> CGRect {
    let scale = min(box.width / size.width, box.height / size.height)
    let w = size.width * scale
    let h = size.height * scale
    return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
  }

  func photo(_ picture: Picture) -> CGRect {
    let screen = picture.screen
    return fit(
      CGSize(width: screen.width, height: screen.height),
      in: CGRect(x: panel.minX + 90, y: panel.minY + 120, width: 300, height: 450))
  }

  func targets(_ drawing: PKDrawing, count: Int) -> [Int] {
    var result = IndexSet()
    for stroke in drawing.strokes {
      let rect = stroke.renderBounds.intersection(
        CGRect(x: 0, y: 0, width: width * CGFloat(count), height: height))
      guard !rect.isNull, !rect.isEmpty else { continue }
      let first = Int(rect.minX / width)
      let last = min(count - 1, Int(rect.maxX.nextDown / width))
      if first <= last { result.insert(integersIn: first...last) }
    }
    return Array(result)
  }

  @MainActor
  func render(_ picture: Picture, original: Data, drawing: PKDrawing, index: Int) throws -> Data {
    guard let image = UIImage(data: original) else { throw ExchangeError.invalid }
    let size = CGSize(width: picture.screen.width, height: picture.screen.height)
    let region = cell(index)
    var crop = panel.offsetBy(dx: region.minX, dy: 0)
    for stroke in drawing.strokes where stroke.renderBounds.intersects(region) {
      crop = crop.union(stroke.renderBounds.insetBy(dx: -12, dy: -12).intersection(region))
    }
    let page = fit(crop.size, in: CGRect(origin: .zero, size: size))
    let scale = page.width / crop.width
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    // Render just this slice. The receiver expects the original pixel dimensions.
    let ink = drawing.image(from: crop, scale: scale)
    return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      context.cgContext.translateBy(x: page.minX, y: page.minY)
      context.cgContext.scaleBy(x: scale, y: scale)
      let rect = photo(picture).offsetBy(dx: region.minX - crop.minX, dy: -crop.minY)
      image.draw(in: rect)
      UIColor(white: 0.84, alpha: 1).setStroke()
      context.stroke(rect.insetBy(dx: -0.5, dy: -0.5))
      ink.draw(in: CGRect(origin: .zero, size: crop.size))
    }
  }
}

@MainActor
final class BoardSession: NSObject, ObservableObject, PKCanvasViewDelegate {
  var layout = BoardLayout()
  let canvas = PKCanvasView()
  weak var surface: BoardSurface?
  @Published var cards: [Picture] = []
  @Published var targets: [Int] = []
  @Published var busy = false
  @Published var feedback: String?
  @Published var failure: String?
  @Published var tool = InkTool.red { didSet { canvas.tool = tool.tool } }
  @Published var finger = false {
    didSet { canvas.drawingPolicy = finger ? .anyInput : .pencilOnly }
  }
  private var requests: [String: UUID] = [:]
  private var delivered = Set<UUID>()
  private var incoming: [Picture] = []

  override init() {
    super.init()
    canvas.delegate = self
    canvas.drawingPolicy = .pencilOnly
    canvas.tool = tool.tool
    canvas.isOpaque = false
    canvas.backgroundColor = .clear
    canvas.overrideUserInterfaceStyle = .light
    canvas.contentInsetAdjustmentBehavior = .never
    canvas.bounces = false
    canvas.bouncesZoom = false
    canvas.maximumZoomScale = 4
    canvas.accessibilityIdentifier = "board-canvas"
  }

  func update(_ items: [TimelineItem]) {
    incoming = items.filter { $0.message == nil }.flatMap { event in
      event.turn.post.images.map { Picture(turn: event.turn, screen: $0) }
    }
    // A refresh must never move an image underneath an unsent note.
    if !busy && canvas.drawing.strokes.isEmpty { arrange() }
  }

  private func arrange() {
    guard
      cards.map(\.id) != incoming.map(\.id)
        || cards.first?.turn.post.project.name != incoming.first?.turn.post.project.name
        || cards.map({ $0.turn.post.token }) != incoming.map({ $0.turn.post.token })
    else { return }
    cards = incoming
    surface?.reload()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) { surface?.align() }
  func scrollViewDidZoom(_ scrollView: UIScrollView) { surface?.align() }

  func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
    guard !busy else { return }
    targets = layout.targets(canvas.drawing, count: cards.count)
    if !targets.isEmpty { feedback = nil }
    if targets.isEmpty { arrange() }
  }

  func send(_ exchange: Exchange) async {
    guard !busy, !targets.isEmpty else { return }
    busy = true
    canvas.isUserInteractionEnabled = false
    defer {
      canvas.isUserInteractionEnabled = true
      busy = false
    }
    let drawing = canvas.drawing
    let indices = targets
    var confirmed = 0
    do {
      for index in indices {
        let picture = cards[index]
        let source = try await exchange.open(picture)
        let png = try autoreleasepool {
          try layout.render(picture, original: source.original, drawing: drawing, index: index)
        }
        // Retrying an identical crop reuses its UUID. An edit after a partial
        // failure must not be dropped just because the card index is unchanged.
        let key = picture.id + "/" + picture.turn.post.token + "/" + SyncClient.digest(png)
        let id = requests[key] ?? UUID()
        requests[key] = id
        if !delivered.contains(id) {
          try await exchange.save(
            picture, baseline: source, ink: png, text: nil, audio: nil, id: id)
          delivered.insert(id)
        }
        confirmed += 1
      }
      requests.removeAll()
      delivered.removeAll()
      canvas.drawing = PKDrawing()
      canvas.undoManager?.removeAllActions()
      targets = []
      feedback = String(indices.count) + " 枚を会話に送りました"
      arrange()
    } catch {
      failure =
        "送信済み " + String(confirmed) + " / " + String(indices.count)
        + " 枚。接続を確認して再送してください。\n" + error.localizedDescription
    }
  }
}

// Keep a project's in-progress drawing when switching to the conversation.
@MainActor
final class BoardShelf: ObservableObject {
  private var sessions: [String: BoardSession] = [:]
  func session(for key: String) -> BoardSession {
    if let session = sessions[key] { return session }
    let session = BoardSession()
    sessions[key] = session
    return session
  }
}

private final class PaperCard: UIView {
  let photo = UIImageView()
  private var loader: Task<Void, Never>?

  init(picture: Picture, index: Int, exchange: Exchange, layout: BoardLayout) {
    super.init(frame: layout.cell(index))
    let divider = CAShapeLayer()
    divider.strokeColor = UIColor(white: 0.75, alpha: 1).cgColor
    divider.lineDashPattern = [5, 7]
    let path = UIBezierPath()
    path.move(to: CGPoint(x: 0, y: 12))
    path.addLine(to: CGPoint(x: 0, y: layout.height - 12))
    divider.path = path.cgPath
    if index > 0 { layer.addSublayer(divider) }

    let post = picture.turn.post
    let context = UILabel(
      frame: CGRect(x: layout.panel.minX + 12, y: layout.panel.minY + 8, width: 456, height: 24))
    context.font = .systemFont(ofSize: 17, weight: .semibold)
    context.textColor = .systemIndigo
    context.text = post.projectLabel
    context.adjustsFontSizeToFitWidth = true
    context.minimumScaleFactor = 0.72
    context.lineBreakMode = .byTruncatingMiddle
    let title = UILabel(
      frame: CGRect(x: layout.panel.minX + 30, y: layout.panel.minY + 30, width: 420, height: 30))
    title.font = .systemFont(ofSize: 22, weight: .semibold)
    title.textColor = UIColor(white: 0.16, alpha: 1)
    title.text = picture.screen.caption.isEmpty ? picture.screen.name : picture.screen.caption
    let detail = UILabel(
      frame: CGRect(x: layout.panel.minX + 30, y: layout.panel.minY + 62, width: 420, height: 26))
    detail.font = .systemFont(ofSize: 17, weight: .medium)
    detail.textColor = UIColor(white: 0.36, alpha: 1)
    detail.text = [post.round, post.speaker, post.message].joined(separator: "  ·  ")
    for label in [context, title, detail] {
      label.textAlignment = .center
      addSubview(label)
    }
    photo.frame = layout.photo(picture)
    photo.backgroundColor = .white
    photo.contentMode = .scaleAspectFit
    photo.layer.shadowOpacity = 0.12
    photo.layer.shadowRadius = 9
    photo.layer.shadowOffset = CGSize(width: 0, height: 3)
    photo.layer.shadowPath = UIBezierPath(rect: photo.bounds).cgPath
    photo.layer.borderWidth = 0.7
    photo.layer.borderColor = UIColor(white: 0.85, alpha: 1).cgColor
    addSubview(photo)
    loader = Task { [weak self] in
      do {
        let preview = try await exchange.thumbnail(picture)
        try Task.checkCancellation()
        self?.photo.image = UIImage(cgImage: preview)
      } catch {
        self?.photo.image = UIImage(systemName: "wifi.exclamationmark")
      }
    }
  }
  required init?(coder: NSCoder) { fatalError() }
  deinit { loader?.cancel() }
}

// The photos sit below a transparent PKCanvasView. Its own scroll view is the
// only gesture owner, and the photo strip follows the same scale and offset.
final class BoardSurface: UIView {
  let session: BoardSession
  let exchange: Exchange
  private let strip = UIView()
  private var visible: [Int: PaperCard] = [:]
  private var priorSize = CGSize.zero
  private var previousCount = 0
  private var layingOut = false

  init(session: BoardSession, exchange: Exchange) {
    self.session = session
    self.exchange = exchange
    super.init(frame: .zero)
    clipsToBounds = true
    backgroundColor = UIColor(white: 0.93, alpha: 1)
    let paper = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
      UIColor(red: 0.986, green: 0.983, blue: 0.968, alpha: 1).setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
      UIColor(white: 0.86, alpha: 1).setFill()
      ctx.cgContext.fillEllipse(in: CGRect(x: 9, y: 9, width: 1.5, height: 1.5))
    }
    strip.backgroundColor = UIColor(patternImage: paper)
    strip.isUserInteractionEnabled = false
    addSubview(strip)
    addSubview(session.canvas)
    session.surface = self
  }
  required init?(coder: NSCoder) { fatalError() }

  func reload() {
    for card in visible.values { card.removeFromSuperview() }
    visible.removeAll()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let count = session.cards.count
    guard bounds.width > 0, bounds.height > 0, count > 0 else { return }
    guard bounds.size != priorSize || count != previousCount else {
      align()
      return
    }
    layingOut = true
    let canvas = session.canvas
    let columns = CGFloat(min(2, count))
    var scale = min(bounds.width / (480 * columns), bounds.height / 720)
    if canvas.drawing.strokes.isEmpty && !session.busy {
      session.layout = BoardLayout(
        width: max(480, bounds.width / (scale * columns)),
        height: max(720, bounds.height / scale))
      for card in visible.values { card.removeFromSuperview() }
      visible.removeAll()
    }
    let layout = session.layout
    scale = max(
      scale, bounds.height / layout.height, bounds.width / (layout.width * CGFloat(count)))
    let oldScale = canvas.zoomScale
    let restore = priorSize == .zero && canvas.bounds.width > 0 && !canvas.drawing.strokes.isEmpty
    let follow =
      !restore
      && (previousCount == 0
        || canvas.contentOffset.x + canvas.bounds.width >= canvas.contentSize.width - 2)
    let oldX = canvas.contentOffset.x / oldScale
    let oldY = canvas.contentOffset.y / oldScale
    let zoom =
      !restore && (priorSize == .zero || abs(oldScale - canvas.minimumZoomScale) < 0.001)
      ? scale : max(scale, oldScale)
    priorSize = bounds.size
    previousCount = count
    let size = CGSize(width: layout.width * CGFloat(count), height: layout.height)
    canvas.frame = bounds
    canvas.minimumZoomScale = min(1, scale)
    canvas.zoomScale = 1
    canvas.contentSize = size
    canvas.minimumZoomScale = scale
    canvas.maximumZoomScale = max(4, scale * 3)
    canvas.zoomScale = zoom
    canvas.contentSize = CGSize(width: size.width * zoom, height: size.height * zoom)
    canvas.contentOffset = CGPoint(
      x: follow ? max(0, canvas.contentSize.width - bounds.width) : oldX * zoom,
      y: oldY * zoom)
    layingOut = false
    align()
  }

  func align() {
    let canvas = session.canvas
    guard !layingOut, canvas.superview === self, bounds.width > 0, !session.cards.isEmpty else {
      return
    }
    let scale = canvas.zoomScale
    let layout = session.layout
    let width = layout.width * CGFloat(session.cards.count)
    let padX = max(0, (bounds.width - width * scale) / 2)
    let padY = max(0, (bounds.height - layout.height * scale) / 2)
    let inset = UIEdgeInsets(top: padY, left: padX, bottom: padY, right: padX)
    if canvas.contentInset != inset { canvas.contentInset = inset }
    let offset = canvas.contentOffset
    strip.frame = CGRect(
      x: -offset.x, y: -offset.y, width: width * scale, height: layout.height * scale)
    let first = max(0, Int(floor(offset.x / (scale * layout.width))) - 1)
    let end = min(
      session.cards.count, Int(ceil((offset.x + bounds.width) / (scale * layout.width))) + 1)
    guard first < end else { return }
    for (i, view) in visible where !(first..<end).contains(i) {
      view.removeFromSuperview()
      visible[i] = nil
    }
    for i in first..<end {
      if visible[i] == nil {
        let card = PaperCard(
          picture: session.cards[i], index: i, exchange: exchange, layout: layout)
        strip.addSubview(card)
        visible[i] = card
      }
      let view = visible[i]!
      view.transform = CGAffineTransform(scaleX: scale, y: scale)
      view.center = CGPoint(x: layout.cell(i).midX * scale, y: layout.height / 2 * scale)
    }
  }
}

private struct BoardCanvas: UIViewRepresentable {
  let session: BoardSession
  let exchange: Exchange
  func makeUIView(context: Context) -> BoardSurface {
    BoardSurface(session: session, exchange: exchange)
  }
  func updateUIView(_ view: BoardSurface, context: Context) {}
}

struct BoardView: View {
  @ObservedObject var session: BoardSession
  let items: [TimelineItem]
  let exchange: Exchange
  let refresh: () async -> Void

  var body: some View {
    VStack(spacing: 0) {
      if session.cards.isEmpty {
        ContentUnavailableView(
          "まだ画像がありません", systemImage: "photo.on.rectangle",
          description: Text("画像が投稿されるとここに並びます。"))
      } else {
        BoardCanvas(session: session, exchange: exchange)
        Divider()
        HStack {
          Text(session.feedback ?? (String(session.cards.count) + " 枚  ·  点線までが各画像の余白です"))
            .lineLimit(1).minimumScaleFactor(0.7)
          Spacer()
          Button("最新へ", systemImage: "arrow.right.to.line") {
            let canvas = session.canvas
            canvas.setZoomScale(canvas.minimumZoomScale, animated: false)
            canvas.setContentOffset(
              CGPoint(
                x: max(-canvas.contentInset.left, canvas.contentSize.width - canvas.bounds.width),
                y: -canvas.contentInset.top), animated: true)
          }.accessibilityIdentifier("board-latest")
        }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal).padding(.top, 9)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 18) {
            tools
            Spacer()
            actions
          }
          VStack {
            HStack { tools }
            HStack { actions }
          }
        }.padding(12).disabled(session.busy)
      }
    }
    .background(.regularMaterial)
    .onChange(of: items.map { $0.id + $0.turn.post.token + $0.turn.post.project.name }, initial: true) { _, _ in
      session.update(items)
    }
    .alert(
      "送信できませんでした",
      isPresented: Binding(
        get: { session.failure != nil },
        set: { if !$0 { session.failure = nil } })
    ) {
      Button("閉じる", role: .cancel) {}
    } message: {
      Text(session.failure ?? "")
    }
  }

  @ViewBuilder private var tools: some View {
    HStack(spacing: 6) {
      ForEach(InkTool.allCases, id: \.self) { tool in
        Button {
          session.tool = tool
        } label: {
          Image(systemName: tool == .eraser ? "eraser" : "pencil.tip")
            .foregroundStyle(tool == .red ? Color.red : tool == .blue ? .blue : .primary)
            .frame(width: 40, height: 40)
            .background(session.tool == tool ? Color.indigo.opacity(0.15) : .clear, in: Circle())
        }.accessibilityLabel(tool.rawValue)
      }
    }
    Divider().frame(height: 24)
    Button("取り消す", systemImage: "arrow.uturn.backward") { session.canvas.undoManager?.undo() }
      .labelStyle(.iconOnly)
    Button("やり直す", systemImage: "arrow.uturn.forward") { session.canvas.undoManager?.redo() }
      .labelStyle(.iconOnly)
  }

  @ViewBuilder private var actions: some View {
    Toggle("指でも描く", systemImage: "hand.draw", isOn: $session.finger)
      .toggleStyle(.button).labelStyle(.iconOnly).accessibilityIdentifier("board-finger")
    Button {
      Task {
        await session.send(exchange)
        await refresh()
      }
    } label: {
      if session.busy {
        ProgressView()
      } else {
        Label(
          session.targets.isEmpty ? "画像を送る" : String(session.targets.count) + " 枚を送る",
          systemImage: "paperplane.fill")
      }
    }.buttonStyle(.borderedProminent).disabled(session.targets.isEmpty)
      .accessibilityIdentifier("board-send")
  }
}
