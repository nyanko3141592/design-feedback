import CryptoKit
import ImageIO
import PencilKit
import XCTest

@testable import DesignFeedback

final class ExchangeTests: XCTestCase {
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
  func testBoardBoundariesAndExtendedMargins() {
    let board = BoardLayout(width: 480, height: 1100)
    let drawing = PKDrawing(strokes: [line(450, 510, y: 1000)])
    XCTAssertEqual(board.targets(drawing, count: 3), [0, 1])
    XCTAssertEqual(board.targets(PKDrawing(strokes: [line(1000, 1100, y: 35)]), count: 3), [2])
    XCTAssertEqual(board.targets(PKDrawing(), count: 3), [])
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
    try Data(json.utf8).write(to: file)
    let exchange = Exchange()
    let board = BoardSession()
    let items = TimelineItem.history(try await exchange.scan(root).turns)
    board.update(items)
    XCTAssertEqual(board.cards.count, 2)
    board.canvas.drawing = PKDrawing(strokes: [line(100, 200, y: 660), line(620, 710, y: 650)])
    board.canvasViewDrawingDidChange(board.canvas)
    board.update([items[1]])
    XCTAssertEqual(board.cards.count, 2)
    let missing = next.appending(path: "1-home.png")
    try FileManager.default.removeItem(at: missing)
    await board.send(exchange)
    XCTAssertNotNil(board.failure)
    XCTAssertEqual(board.targets, [0, 1])
    try original.write(to: missing)
    await board.send(exchange)
    let result = try await exchange.scan(root)
    XCTAssertEqual(result.turns.map { $0.messages.count }, [1, 1])
    XCTAssertTrue(board.canvas.drawing.strokes.isEmpty)
    XCTAssertEqual(board.cards.count, 1)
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
