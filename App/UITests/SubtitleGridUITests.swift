import XCTest

/// Grid button cycles the preview grid, and the subtitle sheet accepts text and a line break and closes.
final class SubtitleGridUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro"]
        app.launch()
    }

    func waitForTimeline() {
        let timeline = app.descendants(matching: .any)["timeline"].firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
    }

    func testGridButtonCyclesTheOverlayKinds() {
        waitForTimeline()
        let grid = app.buttons["Grid"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "the grid button is in the top bar")
        XCTAssertEqual(grid.value as? String, "Off")
        grid.tap()
        XCTAssertEqual(app.buttons["Grid"].firstMatch.value as? String, "3×3")
        app.buttons["Grid"].firstMatch.tap()
        XCTAssertEqual(app.buttons["Grid"].firstMatch.value as? String, "4×4")
    }

    func testSubtitleSheetAcceptsTextAndLineBreakThenCloses() {
        waitForTimeline()
        // add a subtitle from the Text menu; it becomes selected and its tool row offers the sheet
        let text = app.buttons["Text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the Text menu is shown")
        text.tap()
        let add = app.buttons["Add subtitle"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "the Text menu offers Add subtitle")
        add.tap()
        let tool = app.buttons["Subtitle"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10), "the subtitle tool is shown")
        tool.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the subtitle sheet opens")
        field.tap()
        field.typeText("Hello")
        app.buttons["subtitleLineBreak"].firstMatch.tap()
        field.typeText("World")
        app.buttons["applySubtitle"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Done closes the subtitle sheet")
    }
}
