import PencilKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

@MainActor
final class BoardSession: NSObject, ObservableObject, PKCanvasViewDelegate {
  var layout = BoardLayout()
  let canvas = PKCanvasView()
  weak var surface: BoardSurface?
  @Published var cards: [Picture] = []
  @Published var targets: [Int] = []
  @Published var groupTarget: String?
  var groups: [String: String] {
    var result = [String: String]()
    for card in cards {
      for group in card.turn.post.groups ?? [] where group.members.contains(card.screen.id) {
        result[card.turn.id + "/" + group.id] = group.title + " · " + card.turn.post.round
      }
    }
    return result
  }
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
    canvas.showsHorizontalScrollIndicator = false
    canvas.showsVerticalScrollIndicator = false
    canvas.bounces = false
    canvas.bouncesZoom = false
    canvas.maximumZoomScale = 4
    canvas.accessibilityIdentifier = "board-canvas"
  }

  func update(_ items: [TimelineItem]) {
    incoming = BoardLayout.pictures(items)
    // A refresh must never move an image underneath an unsent note.
    if !busy && canvas.drawing.strokes.isEmpty { arrange() }
  }

  private func arrange() {
    guard
      cards.map(\.id) != incoming.map(\.id)
        || cards.first?.turn.post.project.name != incoming.first?.turn.post.project.name
        || cards.map({ $0.turn.post.token }) != incoming.map({ $0.turn.post.token })
    else { return }
    groupTarget = nil
    layout = BoardLayout(incoming)
    cards = incoming
    surface?.reload()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) { surface?.align() }
  func scrollViewDidZoom(_ scrollView: UIScrollView) { surface?.align() }

  func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
    guard !busy else { return }
    targets = layout.regions(canvas.drawing).keys.sorted()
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
    let crops = layout.regions(drawing)
    let group = groupTarget
    let indices =
      group.map { key in layout.slots.indices.filter { layout.slots[$0].group == key } }
      ?? crops.keys.sorted()
    guard !indices.isEmpty else { return }
    var confirmed = 0
    var references = [String]()
    do {
      for index in indices where group == nil {
        let picture = cards[index]
        let source = try await exchange.open(picture)
        let png = try autoreleasepool {
          try layout.render(
            picture, original: source.original, drawing: drawing, index: index, crop: crops[index]!)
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
        references.append(
          picture.turn.post.round + "/" + picture.screen.id + " " + id.uuidString.lowercased())
        confirmed += 1
      }
      // The existing wire format requires every image reply to reference a
      // real original with matching dimensions. Attach the overview to the
      // largest participating original and link the crops in its ordinary note.
      if indices.count > 1 || group != nil,
        let anchor = indices.max(by: {
          cards[$0].screen.width * cards[$0].screen.height < cards[$1].screen.width
            * cards[$1].screen.height
        })
      {
        let picture = cards[anchor]
        let map = try await layout.snapshot(
          cards: cards, indices: indices, anchor: anchor, drawing: drawing, exchange: exchange)
        let note: String
        if let group {
          note =
            "セット全体 · " + (groups[group] ?? group) + "\n"
            + indices.map { cards[$0].screen.id }.joined(separator: ", ")
        } else {
          note = "マップ全体図\n" + references.joined(separator: "\n")
        }
        let key = note + SyncClient.digest(map)
        let id = requests[key] ?? UUID()
        requests[key] = id
        let source = try await exchange.open(picture)
        try await exchange.save(picture, baseline: source, ink: map, text: note, audio: nil, id: id)
      }
      requests.removeAll()
      delivered.removeAll()
      canvas.drawing = PKDrawing()
      canvas.undoManager?.removeAllActions()
      targets = []
      groupTarget = nil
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
    sessions = sessions.filter {
      $0.value.busy || !$0.value.canvas.drawing.strokes.isEmpty || $0.value.surface != nil
    }
    let session = BoardSession()
    sessions[key] = session
    return session
  }
}

private final class PaperCard: UIView {
  private let photo = UIImageView()
  private let label = UILabel()
  private var loader: Task<Void, Never>?
  init(picture: Picture, slot: BoardLayout.Slot, exchange: Exchange) {
    super.init(frame: .zero)
    label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
      for: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), maximumPointSize: 18)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = UIColor { traits in
      UIColor(white: traits.userInterfaceStyle == .dark ? 0.82 : 0.30, alpha: 1)
    }
    label.text = slot.title
    label.adjustsFontSizeToFitWidth = true
    addSubview(label)
    photo.backgroundColor = .white
    photo.contentMode = .scaleAspectFit
    photo.layer.borderWidth = 0.5
    photo.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
    addSubview(photo)
    loader = Task { [weak self] in
      do {
        let preview = try await exchange.thumbnail(picture)
        try Task.checkCancellation()
        self?.photo.image = UIImage(cgImage: preview)
      } catch {
        if !Task.isCancelled { self?.photo.image = UIImage(systemName: "wifi.exclamationmark") }
      }
    }
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    label.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 22)
    photo.frame = CGRect(x: 0, y: 26, width: bounds.width, height: bounds.height - 26)
  }
  required init?(coder: NSCoder) { fatalError() }
  deinit { loader?.cancel() }
}

// Claim only direct touches beginning at the right edge, before PencilKit's
// optional finger drawing can turn the swipe into a stroke.
private final class TimelinePull: UIGestureRecognizer {
  private var start = CGPoint.zero
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    guard let view, state == .possible, touches.count == 1, let touch = touches.first,
      touch.type == .direct, touch.location(in: view).x >= view.bounds.maxX - 36
    else {
      state = state == .possible ? .failed : .cancelled
      return
    }
    start = touch.location(in: view)
    state = .began
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    guard let point = touches.first?.location(in: view) else { return }
    let dx = start.x - point.x
    if dx > 40 && dx > abs(point.y - start.y) { state = .ended }
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
    state = .cancelled
  }
}

final class BoardSurface: UIView {
  let session: BoardSession
  private let exchange: Exchange
  private let diagram = DiagramView()
  var openTimeline: (() -> Void)?
  @objc private func pullTimeline(_ gesture: UIGestureRecognizer) {
    if gesture.state == .ended { openTimeline?() }
  }
  private let grid = BoardGrid()
  var showsGrid: Bool = true {
    didSet {
      guard oldValue != showsGrid else { return }
      grid.layer.isHidden = !showsGrid
      if showsGrid { align() }
    }
  }
  private let paper = UIView()
  private var visible: [Int: PaperCard] = [:]
  private var priorSize = CGSize.zero
  private var layingOut = false

  init(session: BoardSession, exchange: Exchange) {
    self.session = session
    self.exchange = exchange
    super.init(frame: .zero)
    clipsToBounds = true
    backgroundColor = UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.105, green: 0.111, blue: 0.135, alpha: 1)
        : UIColor(red: 0.953, green: 0.957, blue: 0.969, alpha: 1)
    }
    grid.updateAppearance(traitCollection)
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
      (view: BoardSurface, _: UITraitCollection) in
      view.grid.updateAppearance(view.traitCollection)
    }
    layer.addSublayer(grid.layer)
    paper.isUserInteractionEnabled = false
    diagram.backgroundColor = .clear
    diagram.isUserInteractionEnabled = false
    addSubview(diagram)
    addSubview(paper)
    let edge = TimelinePull(target: self, action: #selector(pullTimeline))
    edge.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    addGestureRecognizer(edge)
    session.canvas.panGestureRecognizer.require(toFail: edge)
    session.canvas.drawingGestureRecognizer.require(toFail: edge)
    addSubview(session.canvas)
    session.surface = self
  }
  required init?(coder: NSCoder) { fatalError() }

  func reload() {
    visible.values.forEach { $0.removeFromSuperview() }
    visible.removeAll()
    priorSize = .zero
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0, !session.cards.isEmpty else { return }
    guard bounds.size != priorSize else {
      align()
      return
    }
    let canvas = session.canvas
    let previous = canvas.bounds.size
    let center = CGPoint(
      x: canvas.bounds.midX / canvas.zoomScale, y: canvas.bounds.midY / canvas.zoomScale)
    let zoom = canvas.zoomScale
    let restore = previous.width > 0 && (priorSize != .zero || !canvas.drawing.strokes.isEmpty)
    layingOut = true
    priorSize = bounds.size
    diagram.frame = bounds
    paper.frame = bounds
    canvas.frame = bounds
    canvas.minimumZoomScale = 0.01
    canvas.maximumZoomScale = 5
    canvas.zoomScale = 1
    canvas.contentSize = session.layout.extent
    layingOut = false
    if restore { move(center, zoom: zoom) } else { focusLatest() }
  }

  private func move(_ point: CGPoint, zoom: CGFloat) {
    let canvas = session.canvas
    let scale = min(canvas.maximumZoomScale, max(canvas.minimumZoomScale, zoom))
    layingOut = true
    canvas.setZoomScale(scale, animated: false)
    let size = session.layout.extent
    canvas.contentSize = CGSize(width: size.width * scale, height: size.height * scale)
    // Do not expose unwritable space beyond PencilKit's drawing area.
    let padX = max(0, (bounds.width - canvas.contentSize.width) / 2)
    let padY = max(0, (bounds.height - canvas.contentSize.height) / 2)
    canvas.contentInset = UIEdgeInsets(top: padY, left: padX, bottom: padY, right: padX)
    canvas.contentOffset = CGPoint(
      x: point.x * scale - bounds.width / 2, y: point.y * scale - bounds.height / 2)
    layingOut = false
    align()
  }

  func fit(_ rect: CGRect) {
    guard rect.width > 0, rect.height > 0 else { return }
    let z = min(bounds.width / rect.width, bounds.height / rect.height)
    session.canvas.minimumZoomScale = min(0.1, z)
    move(CGPoint(x: rect.midX, y: rect.midY), zoom: z)
  }
  func focusLatest() {
    let slots = session.layout.slots
    let keys = Set(slots.suffix(2).compactMap(\.group))
    let frames = slots.enumerated().reduce(CGRect.null) { rect, entry in
      entry.offset >= slots.count - 2 || entry.element.group.map(keys.contains) == true
        ? rect.union(entry.element.bounds) : rect
    }
    let focus = session.layout.links.reduce(frames) { current, link in
      frames.intersects(link.source) || frames.intersects(link.destination)
        ? current.union(link.bounds) : current
    }
    fit(focus.insetBy(dx: -12, dy: -26))
  }
  func fitAll() {
    session.canvas.layer.removeAllAnimations()
    session.canvas.setContentOffset(session.canvas.contentOffset, animated: false)
    fit(session.layout.overview(session.canvas.drawing))
  }

  func align() {
    let canvas = session.canvas
    guard !layingOut, canvas.superview === self, bounds.width > 0 else { return }
    let scale = canvas.zoomScale
    let offset = canvas.contentOffset
    grid.align(
      size: bounds.size, zoom: scale, offset: offset, displayScale: traitCollection.displayScale)
    diagram.align(session.layout.links, zoom: scale, offset: offset)
    let clip = bounds.insetBy(dx: -80, dy: -80)
    for (i, slot) in session.layout.slots.enumerated() {
      let r = slot.image
      let frame = CGRect(
        x: r.minX * scale - offset.x, y: r.minY * scale - offset.y - 26, width: r.width * scale,
        height: r.height * scale + 26)
      guard clip.intersects(frame) else {
        visible.removeValue(forKey: i)?.removeFromSuperview()
        continue
      }
      if visible[i] == nil {
        let view = PaperCard(picture: session.cards[i], slot: slot, exchange: exchange)
        paper.addSubview(view)
        visible[i] = view
      }
      visible[i]?.frame = frame
    }
  }
}

private struct BoardCanvas: UIViewRepresentable {
  let session: BoardSession
  let exchange: Exchange
  let showsGrid: Bool
  let openTimeline: () -> Void
  func makeUIView(context: Context) -> BoardSurface {
    BoardSurface(session: session, exchange: exchange)
  }
  func updateUIView(_ view: BoardSurface, context: Context) {
    view.showsGrid = showsGrid
    view.openTimeline = openTimeline
  }
}

struct BoardView: View {
  @ObservedObject var session: BoardSession
  let items: [TimelineItem]
  let exchange: Exchange

  @Binding var sidebar: Bool
  @Binding var timelineOpen: Bool
  let refresh: () async -> Void
  @AppStorage("board.showGrid") private var showsGrid = true
  @State private var history = false

  var body: some View {
    VStack(spacing: 0) {
      ViewThatFits(in: .horizontal) {
        controls(narrow: false)
        controls(narrow: true)
      }.frame(minHeight: 54).background(.background)
      Divider()
      if session.cards.isEmpty {
        ContentUnavailableView("まだ画像がありません", systemImage: "photo.on.rectangle")
          .overlay(alignment: .trailing) {
            Color.clear.frame(width: 36).contentShape(Rectangle())
              .gesture(
                DragGesture().onEnded { if $0.translation.width < -40 { timelineOpen = true } })
          }
      } else {
        BoardCanvas(
          session: session, exchange: exchange, showsGrid: showsGrid,
          openTimeline: { timelineOpen = true }
        ).ignoresSafeArea(
          edges: .bottom)
      }
    }
    .sheet(isPresented: $history) { BoardHistory(items: items, exchange: exchange) }
    .onChange(
      of: items.map { $0.id + $0.turn.post.token + $0.turn.post.project.name }, initial: true
    ) { _, _ in session.update(items) }
    .task(id: session.feedback) {
      guard session.feedback != nil else { return }
      do {
        try await Task.sleep(for: .seconds(2))
        session.feedback = nil
      } catch {}
    }
    .alert(
      "送信できませんでした",
      isPresented: Binding(
        get: { session.failure != nil }, set: { if !$0 { session.failure = nil } })
    ) {
      Button("閉じる", role: .cancel) {}
    } message: {
      Text(session.failure ?? "")
    }
  }

  private func controls(narrow: Bool) -> some View {
    HStack(spacing: 0) {
      Button("サイドバー", systemImage: "sidebar.left") {
        timelineOpen = false
        sidebar.toggle()
      }.accessibilityIdentifier(
        "sidebar-toggle")
      Button("会話", systemImage: "bubble.left.and.bubble.right") { timelineOpen.toggle() }
        .foregroundStyle(timelineOpen ? Color.indigo : Color.primary)
      if !narrow {
        if let round = items.last(where: { $0.message == nil })?.turn.post.round {
          Button {
            history = true
          } label: {
            Text("#" + String(Int(round.dropFirst()) ?? 0)).font(.subheadline.monospacedDigit())
          }.accessibilityLabel("版履歴")
        }
        Spacer(minLength: 4)
        ForEach(InkTool.allCases, id: \.self) { tool in toolButton(tool) }
        Button("取り消す", systemImage: "arrow.uturn.backward") { session.canvas.undoManager?.undo() }
        Button("やり直す", systemImage: "arrow.uturn.forward") { session.canvas.undoManager?.redo() }
      } else {
        Menu {
          ForEach(InkTool.allCases, id: \.self) { tool in
            Button(tool.rawValue) { session.tool = tool }
          }
          Button("やり直す", systemImage: "arrow.uturn.forward") { session.canvas.undoManager?.redo() }
        } label: {
          Image(systemName: session.tool == .eraser ? "eraser" : "pencil.tip").foregroundStyle(
            session.tool == .blue ? Color.blue : session.tool == .red ? .red : .primary
          )
          .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(session.tool.rawValue)
        Button("取り消す", systemImage: "arrow.uturn.backward") { session.canvas.undoManager?.undo() }
      }
      Spacer(minLength: 2)
      Menu {
        if !session.groups.isEmpty {
          Menu("返信先", systemImage: "square.stack") {
            Button("画像ごと") { session.groupTarget = nil }
            ForEach(session.groups.keys.sorted(), id: \.self) { key in
              Button("セット全体 · " + (session.groups[key] ?? key)) { session.groupTarget = key }
            }
          }
        }
        Button("版履歴", systemImage: "clock.arrow.circlepath") { history = true }
        Button("最新へ", systemImage: "arrow.right.to.line") { session.surface?.focusLatest() }
        Toggle("グリッドを表示", systemImage: "grid", isOn: $showsGrid)
        Toggle("指でも描く", systemImage: "hand.draw", isOn: $session.finger).accessibilityIdentifier(
          "board-finger")
      } label: {
        Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44).contentShape(
          Rectangle())
      }.accessibilityIdentifier("board-more").accessibilityLabel("その他")
      Button("全体を表示", systemImage: "arrow.up.left.and.arrow.down.right") {
        session.surface?.fitAll()
      }.accessibilityIdentifier("board-fit")
      Button {
        Task {
          await session.send(exchange)
          await refresh()
        }
      } label: {
        HStack(spacing: 5) {
          if session.busy {
            ProgressView().tint(.white)
            if !narrow { Text("送信中") }
          } else if session.feedback != nil {
            Image(systemName: "checkmark")
            if !narrow { Text("送信済み") }
          } else {
            Image(systemName: "paperplane.fill")
            if !narrow {
              Text(
                session.groupTarget != nil
                  ? "セットに送信" : session.targets.isEmpty ? "送信" : "\(session.targets.count)枚を送る"
              )
            }
          }
        }.foregroundStyle(
          session.targets.isEmpty && session.feedback == nil
            ? Color(uiColor: .secondaryLabel) : .white
        )
        // Keep Fit and the tools in place when the target count changes.
        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, narrow ? 6 : 10)
        .frame(width: narrow ? 44 : 140, height: 38)
        .background(
          session.targets.isEmpty && session.feedback == nil
            ? Color(uiColor: .tertiarySystemFill) : Color(red: 0.31, green: 0.25, blue: 0.84),
          in: Capsule()
        )
        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(MapButtonStyle()).disabled(session.busy || session.targets.isEmpty)
        .accessibilityLabel(
          session.busy
            ? "送信中"
            : session.feedback
              ?? (session.groupTarget != nil
                ? "セットに送信"
                : session.targets.isEmpty ? "送信" : String(session.targets.count) + " 枚を送る")
        )
        .accessibilityIdentifier("board-send")
    }.fixedSize(horizontal: false, vertical: true).labelStyle(.iconOnly).buttonStyle(
      MapButtonStyle()
    ).tint(.primary)
      .font(.title3.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge).padding(
        .horizontal, narrow ? 2 : 12)
  }

  private func toolButton(_ tool: InkTool) -> some View {
    let selected = session.tool == tool
    let ink: Color = tool == .red ? .red : tool == .blue ? .blue : .primary
    return Button {
      session.tool = tool
    } label: {
      Image(systemName: tool == .eraser ? "eraser" : "pencil.tip")
        .foregroundStyle(ink)
        .frame(width: 38, height: 38)
        .background(selected ? ink.opacity(0.10) : .clear, in: Circle())
        .overlay { if selected { Circle().strokeBorder(ink, lineWidth: 1.5) } }
    }.accessibilityLabel(tool.rawValue).accessibilityAddTraits(
      session.tool == tool ? .isSelected : [])
  }
}

struct MapButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).opacity(
      configuration.isPressed ? 0.4 : 1)
  }
}
