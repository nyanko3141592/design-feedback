import CryptoKit
import ImageIO
import PencilKit
import XCTest

@testable import DesignFeedback

final class ExchangeTests: XCTestCase {
  @MainActor func testGridSpacing() {
    for zoom in [CGFloat(0.01), 0.1, 0.5, 0.74, 0.75, 1, 1.49, 1.5, 3, 5] {
      let step = BoardGrid.spacing(at: zoom)
      XCTAssertTrue((24..<48).contains(step))
      XCTAssertEqual(step, BoardGrid.spacing(at: zoom * 2), accuracy: 0.001)
    }
  }

  func testDiagramIsOptionalAndIsolatedByRound() async throws {
    let (root, dir, _) = try fixture()
    let meta = dir.appending(path: "round.json")
    var json = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: meta)) as? [String: Any])
    let home = try XCTUnwrap((json["images"] as? [[String: Any]])?.first)
    var detail = home
    detail["name"] = "2-detail.png"
    detail["id"] = "detail"
    json["images"] = [home, detail]
    try FileManager.default.copyItem(
      at: dir.appending(path: "1-home.png"), to: dir.appending(path: "2-detail.png"))
    for (i, ext)
      in ([["edges": [["from": "home", "to": "detail"]]], "invalid", NSNull()] as [Any])
      .enumerated()
    {
      let round = "r00" + String(i + 1)
      let folder = root.appending(path: "demo/" + round)
      if i > 0 { try FileManager.default.copyItem(at: dir, to: folder) }
      json["round"] = round
      json["token"] = "test-" + round
      json["diagram"] = ext
      try JSONSerialization.data(withJSONObject: json).write(
        to: folder.appending(path: "round.json"))
    }
    let turns = try await Exchange().scan(root).turns
    let cards = BoardLayout.pictures(TimelineItem.history(turns))
    XCTAssertEqual(cards.count, 6)
    let layout = BoardLayout(cards)
    XCTAssertEqual(layout.links.count, 1)
    let link = try XCTUnwrap(layout.links.first)
    let first = try XCTUnwrap(cards.firstIndex { $0.turn.post.round == "r001" })
    XCTAssertEqual(link.source, layout.slots[first].image)
    XCTAssertEqual(link.destination, layout.slots[first + 1].image)
  }

  func testThreadHandoffAndIsolation() {
    let project = Post.Project(id: "one", name: "Demo")
    let topic = Opening(
      project: "one", target: "ipad-" + String(repeating: "a", count: 32), title: "Trip map",
      created: "2026-01-01T00:00:00Z")
    let pending = Conversation.grouped(project, items: [], starts: [topic])
    XCTAssertEqual(pending.map(\.title), ["Trip map"])
    func turn(_ id: String, _ key: String, _ branch: String) -> Turn {
      let p = Post(
        schema: 1, author: nil, project: .init(id: id, name: "Demo"), branch: branch, session: key,
        round: "r001", token: "token", title: "default", message: "Hello", created: topic.created,
        images: [])
      return Turn(root: .temporaryDirectory, post: p, seen: false, messages: [], replyVersion: "")
    }
    let key = topic.target + "-0123456789ab"
    let events = TimelineItem.history([
      turn("one", key, "main"), turn("one", "default-001122334455", "test"),
      turn("two", key, "main"),
    ])
    let rows = Conversation.grouped(project, items: events, starts: [topic])
    XCTAssertEqual(rows.count, 2)
    XCTAssertEqual(rows.first { $0.title == topic.title }?.id, "one/" + key)
    XCTAssertTrue(rows.allSatisfy { $0.items.count == 1 && $0.project.id == "one" })
  }

  @MainActor
  func testLargePreviewIsDownsampled() throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let size = CGSize(width: 1206, height: 2622)
    let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
      context.fill(CGRect(origin: .zero, size: size))
    }
    let image = try Exchange.downsample(CGImageSourceCreateWithData(png as CFData, nil))
    XCTAssertEqual(image.height, 620)
    XCTAssertEqual(image.width, 285, accuracy: 1)
  }

  @MainActor
  private func line(_ x: Int, _ end: Int, y: Int) -> PKStroke {
    let points = (0...20).map { n in
      PKStrokePoint(
        location: CGPoint(x: x + (end - x) * n / 20, y: y),
        timeOffset: Double(n) * 0.01, size: CGSize(width: 6, height: 6),
        opacity: 1, force: 1, azimuth: 0, altitude: 1)
    }
    return PKStroke(
      ink: PKInk(.pen, color: .red),
      path: PKStrokePath(controlPoints: points, creationDate: Date()))
  }

  @MainActor
  func testBoardBoundariesAndExtendedMargins() async throws {
    let (root, _, _) = try fixture()
    let turn = try await Exchange().scan(root).turns[0]
    let picture = Picture(turn: turn, screen: turn.post.images[0])
    let board = BoardLayout([picture, picture, picture])
    let drawing = PKDrawing(strokes: [line(2250, 2470, y: 2240), line(2780, 2810, y: 1500)])
    XCTAssertEqual(board.regions(drawing).keys.sorted(), [0, 1])
    XCTAssertTrue(board.regions(PKDrawing(strokes: [line(2780, 2810, y: 1500)])).isEmpty)
    XCTAssertTrue(board.overview(drawing).contains(drawing.bounds))
    XCTAssertTrue(board.overview(drawing).contains(board.content))
    XCTAssertTrue(board.regions(PKDrawing()).isEmpty)
    let tail = PKDrawing(strokes: [line(2100, 1800, y: 2240)])
    XCTAssertTrue(try XCTUnwrap(board.regions(tail)[0]).contains(tail.bounds))
    XCTAssertEqual(board.slots[1].image.minX - board.slots[0].image.maxX, 36)
    XCTAssertEqual(board.slots.map(\.version), [1, 1, 1])
  }

  @MainActor
  func testGridAndGroupReply() async throws {
    let (root, dir, _) = try fixture()
    let url = dir.appending(path: "round.json")
    var post = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let home = try XCTUnwrap((post["images"] as? [[String: Any]])?.first)
    var images = [home]
    for i in 2...4 {
      let name = "\(i)-item\(i).png"
      var copy = home
      copy["id"] = "item\(i)"
      copy["name"] = name
      images.append(copy)
      try FileManager.default.copyItem(
        at: dir.appending(path: "1-home.png"), to: dir.appending(path: name))
    }
    post["images"] = images
    post["diagram"] = [
      "edges": [
        ["from": "home", "to": "item2", "label": "詳細へ"],
        ["from": "item2", "to": "home"],
        ["from": "item4", "to": "missing"],
      ]
    ]
    post["groups"] = [
      ["id": "icons", "layout": "grid", "title": "候補", "members": ["item2", "item3", "item4"]]
    ]
    try JSONSerialization.data(withJSONObject: post).write(to: url)
    let exchange = Exchange()
    let board = BoardSession()
    board.update(TimelineItem.history(try await exchange.scan(root).turns))
    let slots = board.layout.slots
    XCTAssertEqual(slots.count, 4)
    XCTAssertEqual(board.layout.links.count, 2)
    XCTAssertEqual(board.layout.links.first?.label, "詳細へ")
    XCTAssertNotEqual(board.layout.links.first?.lane, board.layout.links.last?.lane)
    XCTAssertTrue(board.layout.overview(PKDrawing()).contains(board.layout.links[1].bounds))
    XCTAssertLessThan(slots[1].image.height, slots[0].image.height)
    XCTAssertGreaterThan(slots[3].image.minY, slots[1].image.maxY)
    let key = try XCTUnwrap(slots[1].group)
    let header = try XCTUnwrap(board.layout.headers[key])
    let headingInk = PKDrawing(strokes: [
      line(Int(header.minX + 5), Int(header.midX), y: Int(header.midY))
    ])
    XCTAssertEqual(board.layout.addressedGroups(headingInk), [key])
    XCTAssertTrue(board.layout.regions(headingInk).isEmpty)
    XCTAssertEqual(slots[1].cell.size, slots[3].cell.size)
    board.canvas.drawing = PKDrawing(strokes: headingInk.strokes + [line(2410, 2440, y: 2100)])
    let mix = try XCTUnwrap(BoardDelivery(board))
    XCTAssertEqual(mix.groups, [key])
    XCTAssertEqual(mix.parts.count, 2)
    XCTAssertEqual(mix.related.count, 3)
    board.groupTarget = key
    board.canvas.drawing = PKDrawing(strokes: [line(2400, 2600, y: 2050)])
    board.canvasViewDrawingDidChange(board.canvas)
    await board.send(exchange)
    XCTAssertNil(board.failure)
    let result = try await exchange.scan(root)
    XCTAssertEqual(result.turns[0].messages.count, 1)
    let message = try XCTUnwrap(result.turns[0].messages.first)
    XCTAssertNotNil(message.files["ink.png"])
    XCTAssertNotNil(message.files["note.txt"])
  }

  @MainActor
  func testBoardPartialRetryAndStablePlacement() async throws {
    let (root, dir, original) = try fixture()
    let next = root.appending(path: "demo/r002")
    try FileManager.default.copyItem(at: dir, to: next)
    let file = next.appending(path: "round.json")
    let json = try String(contentsOf: file, encoding: .utf8)
      .replacingOccurrences(of: "r001", with: "r002")
      .replacingOccurrences(of: "nonce", with: "nonce2")
      .replacingOccurrences(of: "home", with: "second")
    try FileManager.default.moveItem(
      at: next.appending(path: "1-home.png"), to: next.appending(path: "1-second.png"))
    try Data(json.utf8).write(to: file)
    let exchange = Exchange()
    let board = BoardSession()
    let items = TimelineItem.history(try await exchange.scan(root).turns)
    board.update(items)
    XCTAssertEqual(board.cards.count, 2)
    board.canvas.drawing = PKDrawing(strokes: [
      line(2100, 2200, y: 2680), line(2400, 2500, y: 2680),
    ])
    board.canvasViewDrawingDidChange(board.canvas)
    board.update([items[1]])
    XCTAssertEqual(board.cards.count, 2)
    let missing = next.appending(path: "1-second.png")
    try FileManager.default.removeItem(at: missing)
    await board.send(exchange)
    XCTAssertNotNil(board.failure)
    XCTAssertEqual(board.targets, [0, 1])
    try original.write(to: missing)
    let partial = try await exchange.scan(root)
    XCTAssertTrue(Turn.completed(partial.turns).flatMap(\.messages).isEmpty)
    let sendID = try XCTUnwrap(board.delivery?.id)
    XCTAssertEqual(board.delivery?.parts.filter(\.saved).count, 1)
    let resumed = BoardSession()
    resumed.update(items)
    XCTAssertEqual(resumed.delivery?.id, sendID)
    resumed.update([items[1]])
    await resumed.send(exchange)
    XCTAssertNil(resumed.failure)
    let result = try await exchange.scan(root)
    XCTAssertEqual(result.turns.map { $0.messages.count }.sorted(), [1, 2])
    XCTAssertTrue(resumed.canvas.drawing.strokes.isEmpty)
    XCTAssertEqual(resumed.cards.count, 1)
  }

  @MainActor
  func testStackHistoryAndFreeInk() async throws {
    let (root, _, _) = try fixture()
    let exchange = Exchange()
    let original = try await exchange.scan(root).turns[0]
    var post = original.post
    post.round = "r002"
    post.images[0].hash = "different"
    let changed = Turn(root: root, post: post, seen: false, messages: [], replyVersion: "")
    post.round = "r003"
    let same = Turn(root: root, post: post, seen: false, messages: [], replyVersion: "")
    let history = BoardLayout.history(TimelineItem.history([same, changed, original]))
    XCTAssertEqual(history.map { $0.screen.revision }, [1, 2, 2])
    XCTAssertEqual(history.last?.screen.parentVersionID, "r001/home")
    XCTAssertEqual(BoardLayout.latest(history).map { $0.screen.versionID }, ["r002/home"])
    let session = BoardSession()
    session.update(TimelineItem.history([original]))
    await session.send(exchange)
    let empty = try await exchange.scan(root)
    XCTAssertTrue(empty.turns[0].messages.isEmpty)
    session.canvas.drawing = PKDrawing(strokes: [line(800, 900, y: 1000)])
    session.canvasViewDrawingDidChange(session.canvas)
    let plan = try XCTUnwrap(BoardDelivery(session))
    XCTAssertEqual(plan.parts.count, 1)
    XCTAssertTrue(plan.related.isEmpty)
    await session.send(exchange)
    XCTAssertNil(session.failure)
    let delivered = try await exchange.scan(root)
    XCTAssertEqual(delivered.turns[0].messages.count, 1)
  }
  @MainActor
  func testSavedViewportAndChangeJump() async throws {
    let (root, _, _) = try fixture()
    let exchange = Exchange()
    let original = try await exchange.scan(root).turns[0]
    var post = original.post
    post.round = "r002"
    post.images[0].hash = "updated"
    let changed = Turn(root: root, post: post, seen: false, messages: [], replyVersion: "")
    let items = TimelineItem.history([original, changed])
    func open() -> BoardSurface {
      let session = BoardSession()
      session.update(items)
      let view = BoardSurface(session: session, exchange: exchange)
      view.frame = CGRect(x: 0, y: 0, width: 820, height: 1024)
      view.layoutIfNeeded()
      return view
    }
    let before = open()
    before.fit(CGRect(x: 2350, y: 2200, width: 410, height: 512))
    let after = open()
    XCTAssertEqual(after.session.canvas.zoomScale, 2, accuracy: 0.01)
    XCTAssertEqual(
      after.session.canvas.contentOffset.x, before.session.canvas.contentOffset.x, accuracy: 1)
    after.focusChange()
    XCTAssertEqual(
      after.session.canvas.bounds.midX / after.session.canvas.zoomScale,
      after.session.layout.slots[0].image.midX, accuracy: 1)
  }

  func fixture() throws -> (URL, URL, Data) {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let dir = root.appending(path: "demo/r001")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 600), format: format)
      .pngData { context in
        UIColor.white.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
      }
    let hash = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
    let json = """
      {"schema":1,"project":{"id":"sample","name":"Demo"},"session":"demo","round":"r001","token":"nonce",
      "title":"Home","message":"First post","created":"2020-12-19T00:00:00.000Z",
      "images":[{"name":"1-home.png","id":"home","caption":"Home","hash":"\(hash)","width":300,"height":600,"change":"追加"}]}
      """
    try Data(json.utf8).write(to: dir.appending(path: "round.json"))
    try image.write(to: dir.appending(path: "1-home.png"))
    return (root, dir, image)
  }

  @MainActor
  func testSparseAssetsAndUnknownMetadata() async throws {
    let (root, dir, original) = try fixture()
    try original.write(to: dir.appending(path: "icon.png"))
    let file = dir.appending(path: "round.json")
    let raw = Data(#"{"images":[{"id":"circle","name":"icon.png"}]}"#.utf8)
    try raw.write(to: file)
    let exchange = Exchange()
    let scan = try await exchange.scan(root)
    let turn = try XCTUnwrap(scan.turns.first)
    let image = try XCTUnwrap(turn.post.images.first)
    XCTAssertEqual(image.width, 300)
    XCTAssertEqual(image.caption, "circle")
    XCTAssertEqual(turn.post.round, "r001")
    let input = try await exchange.open(Picture(turn: turn, screen: image))
    XCTAssertEqual(input.original, original)
    let more = Data(
      #"{"future":true,"author":[],"images":[{"id":"i","name":"icon.png","label":"案","version":6}],"groups":[false,{"members":["i","unknown"]}]}"#
        .utf8)
    try more.write(to: file)
    let updated = try await exchange.scan(root)
    let post = try XCTUnwrap(updated.turns.first?.post)
    XCTAssertEqual(post.images.first?.caption, "案")
    XCTAssertEqual(post.groups?.first?.members, ["i"])
    XCTAssertEqual(post.speaker, "エージェント")
    XCTAssertEqual(
      BoardLayout(BoardLayout.pictures(TimelineItem.history(updated.turns))).slots.first?.version, 6
    )
  }

  @MainActor
  func testInkRoundTrip() async throws {
    let (root, dir, original) = try fixture()
    let exchange = Exchange()
    let scan = try await exchange.scan(root)
    let turn = try XCTUnwrap(scan.turns.first)
    XCTAssertTrue(turn.unread)
    let picture = Picture(turn: turn, screen: turn.post.images[0])
    let input = try await exchange.open(picture)
    try await exchange.seen(picture)
    XCTAssertEqual(
      try String(contentsOf: dir.appending(path: "seen.txt"), encoding: .utf8), "nonce")
    let sketch = Sketch()
    sketch.canvas.frame = CGRect(x: 0, y: 0, width: 150, height: 300)
    let points = (0...24).map { n in
      PKStrokePoint(
        location: CGPoint(x: Double(n) * 4 + 20, y: 100), timeOffset: Double(n) * 0.01,
        size: CGSize(width: 5, height: 5), opacity: 1, force: 1, azimuth: 0, altitude: 1)
    }
    let stroke = PKStroke(
      ink: PKInk(.pen, color: .red), path: PKStrokePath(controlPoints: points, creationDate: Date())
    )
    sketch.canvas.drawing = PKDrawing(strokes: [stroke])
    let png = try XCTUnwrap(sketch.render(try XCTUnwrap(UIImage(data: original))))
    let image = try XCTUnwrap(UIImage(data: png))
    XCTAssertEqual(image.size, CGSize(width: 300, height: 600))
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
      data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let sample = image.cgImage!.cropping(to: CGRect(x: 120, y: 200, width: 1, height: 1))!
    context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    XCTAssertGreaterThan(pixel[0], pixel[1])
    let request = UUID()
    for _ in 0..<2 {
      try await exchange.save(
        picture, baseline: input, ink: png, text: "ここを大きく", audio: nil, id: request)
    }
    try await exchange.save(picture, baseline: input, ink: nil, text: "もう少し右", audio: nil)
    let refreshed = try await exchange.scan(root)
    let post = refreshed.turns[0]
    XCTAssertFalse(post.unread)
    XCTAssertEqual(post.messages.count, 2)
    XCTAssertTrue(TimelineItem.history([post]).contains { $0.preview == "あなた · 画像「Home」" })
    let annotated = try XCTUnwrap(post.messages.first { $0.files["ink.png"] != nil })
    let after = try await exchange.open(
      Picture(turn: post, screen: picture.screen, message: annotated))
    XCTAssertEqual(after.original, original)
    XCTAssertEqual(after.annotation, png)
    XCTAssertEqual(after.text, "ここを大きく")
    let clean = try await exchange.open(picture)
    XCTAssertNil(clean.annotation)
    do {
      try await exchange.save(
        picture, baseline: input, ink: nil, text: "変更", audio: nil, id: request)
      XCTFail("Overwrote an existing message")
    } catch ExchangeError.conflict {}
  }

  func testIncompleteOrReplacedPost() async throws {
    let (root, dir, _) = try fixture()
    let exchange = Exchange()
    let result = try await exchange.scan(root)
    let turn = try XCTUnwrap(result.turns.first)
    let picture = Picture(turn: turn, screen: turn.post.images[0])
    let input = try await exchange.open(picture)
    try Data("different".utf8).write(to: dir.appending(path: "1-home.png"))
    do {
      try await exchange.save(picture, baseline: input, ink: nil, text: "late", audio: nil)
      XCTFail("Changed original should prevent writes")
    } catch ExchangeError.conflict {}
    try FileManager.default.removeItem(at: dir.appending(path: "1-home.png"))
    let rescan = try await exchange.scan(root)
    XCTAssertTrue(rescan.turns.isEmpty)
    XCTAssertEqual(rescan.skipped, 1)
  }

  func testRescanCollectsNewPostsInOrderAndKeepsReadsSeparate() async throws {
    let (root, dir, _) = try fixture()
    let exchange = Exchange()
    let initial = try await exchange.scan(root)
    let first = try XCTUnwrap(initial.turns.first)
    try await exchange.seen(Picture(turn: first, screen: first.post.images[0]))
    let next = root.appending(path: "demo/r002")
    try FileManager.default.copyItem(at: dir, to: next)
    let meta = next.appending(path: "round.json")
    let json = try String(contentsOf: meta, encoding: .utf8)
      .replacingOccurrences(of: "r001", with: "r002")
      .replacingOccurrences(of: "nonce", with: "second")
      .replacingOccurrences(of: "00:00:00", with: "00:01:00")
    try Data(json.utf8).write(to: meta)
    let scan = try await exchange.scan(root)
    XCTAssertEqual(scan.turns.map { $0.post.round }, ["r002", "r001"])
    XCTAssertEqual(scan.turns.map { $0.unread }, [true, false])
    let repeated = try await exchange.scan(root)
    XCTAssertEqual(repeated.turns.map { $0.id }, scan.turns.map { $0.id })
  }

  func testLateReplyFollowsTextPostAcrossSessions() async throws {
    let (root, dir, _) = try fixture()
    let exchange = Exchange()
    let first = try await exchange.scan(root).turns[0]
    let picture = Picture(turn: first, screen: first.post.images[0])
    let next = root.appending(path: "second/r001")
    try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
    var post = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "round.json")))
        as? [String: Any])
    post["session"] = "second"
    post["author"] = "実装担当"
    post["images"] = []
    post["created"] = "2020-12-19T00:00:01.000Z"
    try JSONSerialization.data(withJSONObject: post).write(to: next.appending(path: "round.json"))
    let input = try await exchange.open(picture)
    try await exchange.save(picture, baseline: input, ink: nil, text: "最初の画面について", audio: nil)
    let events = TimelineItem.history(try await exchange.scan(root).turns)
    XCTAssertEqual(events.map { $0.turn.post.session }, ["demo", "second", "demo"])
    XCTAssertEqual(events.last?.message?.screen, "home")
    XCTAssertEqual(events[0].preview, "エージェント · First post")
    XCTAssertEqual(events[1].preview, "実装担当 · First post")
    XCTAssertEqual(events.last?.preview, "あなた · メモ「Home」")
    XCTAssertEqual(events.last?.postID, events.first?.id)
    XCTAssertNotEqual(events.last?.postID, events[1].id)
    XCTAssertEqual(Set(events.map(\.id)).count, 3)
  }

  func testSyncEndpointIsAnExplicitMagicDNSOrigin() {
    XCTAssertNotNil(SyncClient.endpoint("http://mini.example.ts.net:8787/"))
    for invalid in [
      "http://example.org:8787", "http://mini.example.ts.net:8787/other",
      "http://user@mini.example.ts.net:8787", "http://mini.example.ts.net:8787?token=abc",
      "http://mini.example.ts.net:8787.example.org",
    ] {
      XCTAssertNil(SyncClient.endpoint(invalid))
    }
  }
}
