import XCTest

// scripts/demo-ipad.sh seeds this simulator with the CLI's synthetic conversation.
final class ConversationTests: XCTestCase {
  @MainActor func testBoardMargins() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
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
