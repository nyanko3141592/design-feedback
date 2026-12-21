import XCTest

// scripts/demo-ipad.sh seeds this simulator with the CLI's synthetic conversation.
final class ConversationTests: XCTestCase {
  @MainActor private func openProject(_ name: String, in app: XCUIApplication) {
    let row = app.buttons["project-" + name]
    XCTAssertTrue(row.waitForExistence(timeout: 12))
    row.tap()
    XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 6))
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
    XCTAssertTrue(app.buttons["project-Fieldnotes"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["project-Design Feedback Demo"].exists)
    capture("01-projects")
    openProject("Design Feedback Demo", in: app)
    let canvas = app.descendants(matching: .any)["board-canvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    capture("02-demo")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    openProject("Fieldnotes", in: app)
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["project-Design Feedback Demo"].exists)
    capture("03-branches")
    app.buttons["会話"].tap()
    app.swipeDown()
    XCTAssertTrue(app.staticTexts["Fieldnotes / main"].waitForExistence(timeout: 6))
    capture("04-posts")
    app.buttons["ボード"].tap()
    XCTAssertTrue(canvas.waitForExistence(timeout: 6))
    app.descendants(matching: .any)["board-finger"].firstMatch.tap()
    func line(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double) {
      let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
      let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy))
      start.press(forDuration: 0.1, thenDragTo: end)
    }
    line(0.69, 0.73, 0.74, 0.79)
    line(0.74, 0.79, 0.86, 0.63)
    let send = app.buttons["board-send"]
    XCTAssertTrue(send.isEnabled)
    capture("05-ink")
    send.tap()
    XCTAssertTrue(app.staticTexts["1 枚を会話に送りました"].waitForExistence(timeout: 10))
    app.buttons["会話"].tap()
    XCTAssertTrue(app.staticTexts["あなた"].waitForExistence(timeout: 8))
    capture("06-reply")
  }

  @MainActor func testBoardMargins() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--local-demo"]
    app.launch()
    openProject("Design Feedback Demo", in: app)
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
    openProject("Design Feedback Demo", in: app)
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
