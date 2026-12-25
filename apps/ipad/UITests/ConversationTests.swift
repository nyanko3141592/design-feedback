import XCTest

// scripts/demo-ipad.sh seeds this simulator with the CLI's synthetic conversation.
final class ConversationTests: XCTestCase {
  private let demo = "thread-Design Feedback Demo--demo"
  private let main = "thread-Fieldnotes-main-default"
  private let compact = "thread-Fieldnotes-feature/compact-default"
  @MainActor private func openDemo(_ app: XCUIApplication) {
    XCTAssertTrue(app.buttons[demo].waitForExistence(timeout: 15))
    app.buttons[demo].tap()
  }

  @MainActor private func fingerMode(_ app: XCUIApplication) {
    app.buttons["board-more"].tap()
    let finger = app.descendants(matching: .any)["指でも描く"].firstMatch
    XCTAssertTrue(finger.waitForExistence(timeout: 4))
    finger.tap()
  }

  @MainActor private func checkTargets(_ app: XCUIApplication, _ identifiers: [String]) {
    for id in identifiers {
      let frame = app.buttons[id].firstMatch.frame
      XCTAssertGreaterThanOrEqual(frame.width, 44, id)
      XCTAssertGreaterThanOrEqual(frame.height, 44, id)
      XCTAssertLessThanOrEqual(frame.maxX, app.frame.maxX, id)
    }
  }

  @MainActor private func capture(_ name: String) {
    let frame = XCTAttachment(
      data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
    frame.name = name
    frame.lifetime = .keepAlways
    add(frame)
  }

  @MainActor func testEdge() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
    openDemo(app)
    let canvas = app.descendants(matching: .any)["board-canvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.965, dy: 0.5))
    a.press(
      forDuration: 0.1,
      thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.5)))
    let close = app.buttons["timeline-close"]
    XCTAssertTrue(close.waitForExistence(timeout: 4))
    let header = close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(
      CGVector(dx: -212, dy: 0))
    header.press(forDuration: 0.1, thenDragTo: header.withOffset(CGVector(dx: 135, dy: 0)))
    XCTAssertTrue(close.waitForNonExistence(timeout: 4))
  }
  @MainActor func test01ProjectSwitch() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
    XCTAssertTrue(app.buttons[compact].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons[demo].label.contains("新着"))
    checkTargets(app, ["new-Fieldnotes", "board-fit", "board-send"])
    capture("01-sidebar")
    app.buttons[demo].tap()
    let canvas = app.descendants(matching: .any)["board-canvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    XCTAssertGreaterThan(canvas.frame.height, app.frame.height * 0.88)
    XCTAssertGreaterThan(canvas.frame.width, app.frame.width * 0.95)
    checkTargets(app, ["sidebar-toggle", "board-fit", "board-send"])
    capture("02-demo")
    app.buttons["版履歴"].firstMatch.tap()
    let prior = app.descendants(matching: .any)["history-r002"].firstMatch
    XCTAssertTrue(prior.waitForExistence(timeout: 5))
    capture("14-history")
    app.buttons["画像の版"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["v2 · r003"].firstMatch.waitForExistence(timeout: 5))
    capture("21-versions")
    app.buttons["投稿回"].firstMatch.tap()
    prior.tap()
    XCTAssertTrue(app.staticTexts["返信"].waitForExistence(timeout: 5))
    capture("15-original")
    app.navigationBars["r002"].buttons.element(boundBy: 0).tap()
    app.buttons["完了"].tap()
    app.buttons["board-more"].tap()
    app.descendants(matching: .any)["board-change"].firstMatch.tap()
    capture("22-change")
    app.buttons["sidebar-toggle"].tap()
    XCTAssertFalse(app.buttons[demo].label.contains("新着"))
    app.buttons[main].tap()
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    capture("03-main")
    app.buttons["board-fit"].tap()
    capture("11-overview")
    fingerMode(app)
    let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.40))
    let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.47, dy: 0.31))
    start.press(forDuration: 0.1, thenDragTo: end)
    end.press(
      forDuration: 0.1,
      thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.30)))
    end.press(
      forDuration: 0.1,
      thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.35)))
    XCTAssertTrue(app.buttons["board-send"].isEnabled)
    capture("12-drawing")
    let boardFrame = canvas.frame
    let edge = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.965, dy: 0.55))
    edge.press(
      forDuration: 0.1,
      thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.55)))
    XCTAssertTrue(app.staticTexts["post-message-main"].waitForExistence(timeout: 6))
    XCTAssertFalse(app.staticTexts["post-message-feature/compact"].exists)
    XCTAssertEqual(canvas.frame, boardFrame)
    XCTAssertTrue(app.buttons["board-send"].isEnabled)
    let first = app.buttons["post-r001-route"].frame
    let second = app.buttons["post-r001-icon-12"].frame
    XCTAssertLessThanOrEqual(second.maxX, app.frame.maxX)
    XCTAssertLessThan(first.maxX, second.minX)
    XCTAssertLessThan(second.height, first.height)
    print("Timeline tiles", first, second)
    capture("18-panel")
    app.buttons["timeline-close"].tap()
    XCTAssertTrue(app.buttons["timeline-close"].waitForNonExistence(timeout: 4))
    XCTAssertTrue(app.buttons["board-send"].isEnabled)
    capture("19-resumed")
    app.buttons["sidebar-toggle"].tap()
    app.buttons[compact].tap()
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    capture("04-compact")
    fingerMode(app)
    func line(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double) {
      let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
      let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy))
      start.press(forDuration: 0.1, thenDragTo: end)
    }
    line(0.48, 0.73, 0.55, 0.79)
    line(0.55, 0.79, 0.72, 0.63)
    let send = app.buttons["board-send"]
    XCTAssertTrue(send.isEnabled)
    capture("05-ink")
    send.tap()
    XCTAssertFalse(send.isEnabled)
    app.buttons["会話"].tap()
    XCTAssertTrue(app.staticTexts["あなた"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["post-message-main"].exists)
    capture("06-reply")
    app.buttons["sidebar-toggle"].tap()
    app.buttons["new-Fieldnotes"].tap()
    let field = app.textFields["thread-title"]
    XCTAssertTrue(field.waitForExistence(timeout: 6))
    field.tap()
    field.typeText("Trip map")
    capture("07-compose")
    app.buttons["create-thread"].tap()
    XCTAssertTrue(app.staticTexts["会話を作成しました"].waitForExistence(timeout: 10))
    capture("08-created")
  }

  @MainActor func testBoardMargins() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
    openDemo(app)
    let canvas = app.descendants(matching: .any)["board-canvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 15))
    canvas.pinch(withScale: 1.6, velocity: 2)
    canvas.swipeUp()
    app.buttons["board-fit"].tap()
    let fitFrame = app.buttons["board-fit"].frame
    print("Map and Fit", canvas.frame, fitFrame)
    capture("09-fit")
    for name in ["16-hidden", "17-visible"] {
      app.buttons["board-more"].tap()
      let grid = app.descendants(matching: .any)["グリッドを表示"].firstMatch
      XCTAssertTrue(grid.waitForExistence(timeout: 4))
      grid.tap()
      XCTAssertTrue(app.buttons["board-fit"].waitForExistence(timeout: 4))
      capture(name)
    }
    fingerMode(app)
    let send = app.buttons["board-send"]
    for x in [0.14, 0.74] {
      let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.84))
      let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: x + 0.11, dy: 0.89))
      start.press(forDuration: 0.1, thenDragTo: end)
    }
    XCTAssertTrue(send.isEnabled)
    XCTAssertTrue(send.label.contains("2"))
    XCTAssertEqual(app.buttons["board-fit"].frame, fitFrame)
    capture("10-writing")
    app.buttons["board-fit"].tap()
    capture("13-fit-ink")
    send.tap()
    XCTAssertFalse(send.isEnabled)
    XCTAssertEqual(app.buttons["board-fit"].frame, fitFrame)
    capture("20-sent")
  }

  @MainActor func testSendImage() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
    openDemo(app)
    let chat = app.buttons["会話"]
    XCTAssertTrue(chat.waitForExistence(timeout: 15))
    chat.tap()
    let post = app.buttons["post-r003-home"]
    XCTAssertTrue(post.waitForExistence(timeout: 15))
    post.tap()
    let finger = app.descendants(matching: .any)["finger"].firstMatch
    XCTAssertTrue(finger.waitForExistence(timeout: 10))
    finger.tap()
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.5))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.55))
    start.press(forDuration: 0.1, thenDragTo: end)
    let send = app.buttons["send-reply"]
    XCTAssertTrue(send.isEnabled)
    send.tap()
    XCTAssertTrue(send.waitForNonExistence(timeout: 10))
  }
}
