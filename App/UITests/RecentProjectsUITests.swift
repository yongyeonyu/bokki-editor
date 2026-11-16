import XCTest

/// Every edit is saved by itself; closing the editor shows it under "Recent projects" on the empty first screen, and a
/// tap opens it again.
final class RecentProjectsUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro"]
        app.launch()
    }

    func testAClosedEditComesBackFromTheFirstScreen() {
        let timeline = app.descendants(matching: .any)["timeline"].firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        // one edit, so there is something worth keeping
        let split = app.buttons["Split"].firstMatch
        XCTAssertTrue(split.waitForExistence(timeout: 10))
        split.tap()
        app.buttons["Close"].firstMatch.tap()
        let card = app.buttons["recentProject"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the first screen lists the edit under Recent projects")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "recent-projects"; shot.lifetime = .keepAlways; add(shot)
        card.tap()
        XCTAssertTrue(timeline.waitForExistence(timeout: 30), "a tap opens it in the editor")
    }
}
