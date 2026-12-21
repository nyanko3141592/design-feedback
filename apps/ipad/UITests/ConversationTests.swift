import XCTest

// scripts/demo-ipad.sh seeds this simulator with the CLI's synthetic conversation.
final class ConversationTests: XCTestCase {
  private let demo = "thread-Design Feedback Demo--demo"
  private let main = "thread-Fieldnotes-main-default"
  private let compact = "thread-Fieldnotes-feature/compact-default"
  @MainActor private func openDemo(_ app: XCUIApplication) {
    XCTAssertTrue(app.buttons[demo].waitForExistence(timeout: 15))
    app.buttons[demo].tap()
    app.buttons["sidebar-toggle"].tap()
  }

  @MainActor private func capture(_ name: String) {
    let frame = XCTAttachment(
      data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
    frame.name = name
    frame.lifetime = .keepAlways
    add(frame)
  }

  @MainActor func test01ProjectSwitch() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
    XCTAssertTrue(app.buttons[compact].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons[demo].label.contains("新着"))
    capture("01-sidebar")
    app.buttons[demo].tap()
    let canvas = app.descendants(matching: .any)["board-canvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons[demo].label.contains("新着"))
    capture("02-demo")
    app.buttons[main].tap()
    XCTAssertTrue(app.staticTexts["1 枚  ·  点線までが各画像の余白です"].waitForExistence(timeout: 6))
    capture("03-main")
    app.buttons["会話"].tap()
    XCTAssertTrue(app.staticTexts["post-message-main"].waitForExistence(timeout: 6))
    XCTAssertFalse(app.staticTexts["post-message-feature/compact"].exists)
    app.buttons[compact].tap()
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    capture("04-compact")
    app.descendants(matching: .any)["board-finger"].firstMatch.tap()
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
    XCTAssertTrue(app.staticTexts["1 枚を会話に送りました"].waitForExistence(timeout: 10))
    app.buttons["会話"].tap()
    XCTAssertTrue(app.staticTexts["あなた"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["post-message-main"].exists)
    capture("06-reply")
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
    canvas.swipeLeft()
    app.buttons["board-latest"].tap()
    let finger = app.descendants(matching: .any)["board-finger"].firstMatch
    XCTAssertTrue(finger.waitForExistence(timeout: 10))
    finger.tap()
    let send = app.buttons["board-send"]
    for x in [0.14, 0.74] {
      let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.84))
      let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: x + 0.11, dy: 0.89))
      start.press(forDuration: 0.1, thenDragTo: end)
    }
    XCTAssertTrue(send.isEnabled)
    XCTAssertTrue(send.label.contains("2"))
    send.tap()
    XCTAssertTrue(app.staticTexts["2 枚を会話に送りました"].waitForExistence(timeout: 12))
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
