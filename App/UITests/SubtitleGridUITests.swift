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
        // The grid is remembered between launches, so a run that stopped half way leaves it on: step round to Off first.
        for _ in 0..<5 where app.buttons["Grid"].firstMatch.value as? String != "Off" { app.buttons["Grid"].firstMatch.tap() }
        XCTAssertEqual(grid.value as? String, "Off")
        grid.tap()
        XCTAssertEqual(app.buttons["Grid"].firstMatch.value as? String, "3×3")
        app.buttons["Grid"].firstMatch.tap()
        XCTAssertEqual(app.buttons["Grid"].firstMatch.value as? String, "4×4")
    }

    func testSubtitleSheetAcceptsTextAndLineBreakThenCloses() {
        waitForTimeline()
        // Text on the main row adds a subtitle at the playhead; it becomes selected and its tool row offers the sheet
        let add = app.buttons["Text"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the main row offers Text")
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

    /// A subtitle and an overlay video in one edit, exported with the subtitles burned in: the path that failed with -11841.
    func testExportWithSubtitleAndOverlayFinishesAndSaves() {
        waitForTimeline()
        // Text on the main row adds a subtitle at the playhead; it becomes selected and its tool row offers the sheet
        let add = app.buttons["Text"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the main row offers Text")
        add.tap()
        let tool = app.buttons["Subtitle"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        tool.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Overlay test")
        app.buttons["applySubtitle"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))

        app.buttons["insertMenu"].firstMatch.tap()
        app.buttons["Add overlay video…"].firstMatch.tap()
        let cell = app.descendants(matching: .any).matching(identifier: "asset-cell").firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "the overlay picker opens with the album")
        cell.tap()
        let addButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add (' OR label BEGINSWITH 'Add 1'")).firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()
        sleep(3)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "editor-with-subtitle-and-overlay"
        shot.lifetime = .keepAlways
        self.add(shot)

        let export = app.buttons["exportVideo"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 30))
        export.tap()
        let start = app.buttons["startExport"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 30), "the export options open")
        start.tap()
        XCTAssertTrue(app.staticTexts["Saved to your library"].waitForExistence(timeout: 1500),
                      "the export with an overlay and subtitles finishes and saves")
    }

    /// The + of the subtitle lane's empty segment: the first tap only selects the stretch, the second adds a subtitle
    /// and opens its text sheet.
    func testEmptySubtitleSegmentInsertsAndOpensTheSheet() {
        waitForTimeline()
        let plus = app.buttons["emptySegment-subtitle"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "the subtitle lane shows an empty segment")
        plus.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertFalse(field.waitForExistence(timeout: 2), "one tap selects the stretch and opens nothing")
        XCTAssertTrue(plus.isSelected, "the stretch shows as selected")
        plus.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the second tap adds a subtitle and opens its text sheet")
    }
}
