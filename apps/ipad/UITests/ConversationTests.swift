import XCTest

// scripts/demo-ipad.sh seeds this simulator with the CLI's synthetic conversation.
final class ConversationTests: XCTestCase {
  @MainActor func testSendImage() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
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
