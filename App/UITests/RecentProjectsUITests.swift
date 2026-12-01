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
        // the same allowance as the first open: under the Mac's load reopening took over 30 s (2 of 11 runs, 2026-12-01)
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "a tap opens it in the editor")
    }

    /// Deleting a project from the list asks first: backing out keeps the row, "Delete project" removes it.
    func testDeletingAProjectFromTheListAsksFirst() {
        let timeline = app.descendants(matching: .any)["timeline"].firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        let split = app.buttons["Split"].firstMatch
        XCTAssertTrue(split.waitForExistence(timeout: 10))
        split.tap()
        app.buttons["Close"].firstMatch.tap()
        let all = app.buttons["See all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 15), "the first screen has See all")
        all.tap()
        XCTAssertTrue(app.buttons["closeProjects"].waitForExistence(timeout: 10), "the projects list is up")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "the list has a project")
        let id = rows.firstMatch.identifier          // the newest project: the one this test just made
        let row = app.buttons[id].firstMatch
        let confirm = app.buttons["Delete project"].firstMatch

        // ask, then back out: the row stays
        row.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Delete"].firstMatch.waitForExistence(timeout: 10), "the row's menu has Delete")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Delete asks before it deletes")
        XCTAssertTrue(row.exists, "nothing is deleted while the question is up")
        let cancel = app.buttons["Cancel"].firstMatch
        // Without a hittable Cancel, tap outside the question to dismiss it, high on the screen: the question sits at the
        // bottom, and a tap there could land on "Delete project" (a run lost the project after "backing out", 2026-12-02)
        if cancel.exists && cancel.isHittable { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap() }
        let gone = Date().addingTimeInterval(10)
        while Date() < gone, confirm.exists { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(confirm.exists, "the question closes")
        XCTAssertTrue(row.exists, "backing out keeps the project")

        // ask again and confirm: the row goes
        row.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Delete"].firstMatch.waitForExistence(timeout: 10), "the row's menu has Delete again")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Delete asks again")
        confirm.tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, row.exists { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(row.exists, "Delete project removes it")
    }
}
