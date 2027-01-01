import XCTest

/// Grid button cycles the preview grid, and the subtitle sheet accepts text and a line break and closes.
final class SubtitleGridUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro", "-portrait-fixture"]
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
        app.goToEditorPage("captions")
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
        // a new subtitle's field starts empty: its default words are not mixed into what is typed (owner, 2026-11-29).
        // Under load the field's value can be read before the last letters reach it ("H", "He" seen 2026-12-01): wait for
        // it, so a failure here means the letters were lost, not that they were late.
        let typed = expectation(for: NSPredicate(format: "value == %@", "Hello"), evaluatedWith: field)
        _ = XCTWaiter.wait(for: [typed], timeout: 5)
        XCTAssertEqual(field.value as? String, "Hello", "only the typed words are in the field (waited 5 s)")
        app.buttons["subtitleLineBreak"].firstMatch.tap()
        field.typeText("World")
        // the line break goes in at the cursor, and the next words after it (it used to give "HelloWorld\n")
        XCTAssertEqual(field.value as? String, "Hello\nWorld", "two lines")
        app.buttons["applySubtitle"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Done closes the subtitle sheet")
    }

    /// A subtitle and an overlay video in one edit, exported with the subtitles burned in: the path that failed with -11841.
    func testExportWithSubtitleAndOverlayFinishesAndSaves() {
        executionTimeAllowance = 1800
        waitForTimeline()
        // Text on the main row adds a subtitle at the playhead; it becomes selected and its tool row offers the sheet
        app.goToEditorPage("captions")
        let add = app.buttons["Text"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the main row offers Text")
        add.tap()
        let tool = app.buttons["Subtitle"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        tool.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // The sheet focuses its own field. A second tap during keyboard presentation can open the edit menu.
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        field.typeText("Overlay test")
        let typed = expectation(for: NSPredicate(format: "value == %@", "Overlay test"), evaluatedWith: field)
        wait(for: [typed], timeout: 15)
        let apply = app.buttons["applySubtitle"].firstMatch
        XCTAssertTrue(apply.wait(for: \.isHittable, toEqual: true, timeout: 10))
        apply.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 20), "Done closes the subtitle sheet")

        app.goToEditorPage("finish")
        app.buttons["decorOverlay"].firstMatch.tap()
        // The newest movie can be a previous export. Use the same rotated 7 s overlay on every run.
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "the overlay picker opens with the album")
        let cell = cells.matching(NSPredicate(format: "value == 'portrait-fixture'")).firstMatch
        for _ in 0..<24 {
            if cell.exists && cell.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(cell.wait(for: \.isHittable, toEqual: true, timeout: 10), "ui-portrait-rotated.mov not found")
        cell.tap()
        let addButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add (' OR label BEGINSWITH 'Add 1'")).firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        let ready = expectation(for: NSPredicate(format: "label CONTAINS 'subs=0.000-3.000' AND label CONTAINS 'ovs=0.000+7.0'"),
                                evaluatedWith: probe)
        wait(for: [ready], timeout: 60)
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
        let result = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Saved to your library", "Export failed"])).firstMatch
        guard result.waitForExistence(timeout: 1500) else {
            return XCTFail("No export result. " + app.descendants(matching: .any)["cutlist"].firstMatch.label)
        }
        XCTAssertEqual(result.label, "Saved to your library", app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
    }

    /// The + of the subtitle lane's empty segment: the first tap only selects the stretch, the second adds a subtitle
    /// and opens its text sheet.
    func testEmptySubtitleSegmentInsertsAndOpensTheSheet() {
        waitForTimeline()
        // the playhead inside the film: the subtitle goes in there, not at the stretch's start (test.md 2-9 (d))
        let timeline = app.descendants(matching: .any)["timeline"].firstMatch
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3)))
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        let playhead = Self.number("playhead", in: probe.label)
        XCTAssertGreaterThan(playhead, 0.5, "the timeline moved: \(probe.label)")
        app.goToEditorPage("captions")
        let plus = app.buttons["emptySegment-subtitle"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "the subtitle lane shows an empty segment")
        plus.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertFalse(field.waitForExistence(timeout: 2), "one tap selects the stretch and opens nothing")
        XCTAssertTrue(plus.isSelected, "the stretch shows as selected")
        XCTAssertFalse(app.buttons["editorHint"].exists, "the cut lesson must stay off the captions page")
        XCTAssertTrue(plus.isHittable, probe.label)
        plus.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the second tap adds a subtitle and opens its text sheet")
        // at the playhead, 3 s long like the Text tool's, not the whole stretch (test.md 2-9 (b))
        let subs = Self.text("subs", in: probe.label).split(separator: "-").compactMap { Double($0) }
        XCTAssertEqual(subs.count, 2, "one subtitle: \(probe.label)")
        if subs.count == 2 {
            XCTAssertEqual(subs[0], playhead, accuracy: 0.25, "it starts at the playhead: \(probe.label)")
            XCTAssertEqual(subs[1] - subs[0], 3, accuracy: 0.1, "it is 3 s long: \(probe.label)")
        }
    }

    /// One `key=value` field of the `cutlist` probe.
    static func text(_ key: String, in label: String) -> String {
        label.split(separator: ";").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } ?? ""
    }
    static func number(_ key: String, in label: String) -> Double { Double(text(key, in: label)) ?? .nan }

    /// Adds a subtitle from the main row and leaves it selected, its own tool row showing.
    private func addSubtitle() {
        waitForTimeline()
        app.goToEditorPage("captions")
        let add = app.buttons["Text"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the main row offers Text")
        add.tap()
        XCTAssertTrue(app.buttons["subtitleTimeTool"].firstMatch.waitForExistence(timeout: 10), "the subtitle row offers Time")
    }

    /// The time popup: + on the length adds a tenth each time, Apply keeps it, and the popup shows it the next time.
    func testTimePopupChangesTheLength() {
        addSubtitle()
        app.buttons["subtitleTimeTool"].firstMatch.tap()
        let length = app.staticTexts["subtitleLength"].firstMatch
        XCTAssertTrue(length.waitForExistence(timeout: 10), "the time popup opens")
        let before = length.label
        for _ in 0..<5 { app.buttons["subtitleLengthPlus"].firstMatch.tap() }
        let changed = length.label
        XCTAssertNotEqual(before, changed, "+ changes the length")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "subtitle-time-popup"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["applySubtitleTime"].firstMatch.tap()
        XCTAssertTrue(length.waitForNonExistence(timeout: 10), "Apply closes the popup")
        app.buttons["subtitleTimeTool"].firstMatch.tap()
        XCTAssertTrue(length.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["subtitleLength"].firstMatch.label, changed, "the new length was kept")
    }

    /// The split at the typing cursor: the cursor put inside the words, the split button makes two subtitles.
    func testSplitAtTheCursorMakesTwoSubtitles() {
        addSubtitle()
        app.buttons["Subtitle"].firstMatch.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the subtitle sheet opens")
        field.tap()
        field.typeText("Hello")
        app.buttons["subtitleLineBreak"].firstMatch.tap()
        field.typeText("World")
        XCTAssertEqual(field.value as? String, "Hello\nWorld", "two lines typed")
        let split = app.buttons["subtitleSplitAtCursor"].firstMatch
        XCTAssertTrue(split.waitForExistence(timeout: 5), "the split button is in the text sheet")
        // put the cursor inside the words: a tap in the empty space right of "Hello" puts it at the end of the first line.
        // (Arrow keys arrive as "←" characters on the iOS 27 simulator and a tap on a word snaps to its edge; the test
        // passed before only because the new subtitle's "자막" was still in the field — the bug fixed 2026-11-29.)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.3)).tap()
        XCTAssertTrue(split.waitForEnabled(timeout: 5), "with the cursor inside the words the split is offered")
        split.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the sheet closes")
        // the list is on the subtitle row, or on the main row once the selection is let go
        let list = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["subtitleListTool", "subtitleListMainTool"])).firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10), "a list button is shown")
        list.tap()
        XCTAssertTrue(app.descendants(matching: .any)["subtitleLine"].firstMatch.waitForExistence(timeout: 10), "the list opens")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "subtitle-split-at-cursor"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "subtitleLine").count, 2, "two subtitles after the split")
    }
}

private extension XCUIElement {
    func waitForEnabled(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline { if isEnabled { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        return isEnabled
    }
}
