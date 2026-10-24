import XCTest

/// A piece is selected, then an add flow starts: the selection is let go *before* the picker covers the editor, and the
/// add flow itself still opens. The two failures this guards against are (a) the old piece staying highlighted behind
/// the picker, and (b) a cancelled picker dropping the user back into another segment's tool row.
///
/// Read back through the test-only "cutlist" probe, which carries `sel=cut|gap|overlay|audio|subtitle|none`.
final class SelectionBeforeAddUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro"]
        app.launch()
    }

    // MARK: helpers

    var timeline: XCUIElement { app.descendants(matching: .any)["timeline"].firstMatch }
    var cutlist: XCUIElement { app.descendants(matching: .any)["cutlist"].firstMatch }

    /// What is selected, from the probe's `sel=` field. "?" when the probe cannot be read at all.
    func selection() -> String {
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == "sel" { return kv[1] }
        }
        return "?"
    }

    func waitForSelection(_ kind: String, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && selection() != kind { Thread.sleep(forTimeInterval: 0.2) }
        return selection() == kind
    }

    func waitForTimeline() {
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        XCTAssertTrue(cutlist.waitForExistence(timeout: 10))
    }

    /// A point on the timeline, x points from its left edge (the timeline is fitted to the width on appear).
    func point(_ x: Double) -> XCUICoordinate {
        timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: timeline.frame.height / 2))
    }

    var width: Double { Double(timeline.frame.width) }

    /// Taps the + at the end of the picture track and waits for the album picker it opens.
    func tapAddVideosAndWaitForPicker() {
        let plus = app.buttons["addVideosTile"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "the + tile is on the timeline")
        plus.tap()
        // the selection is let go in the same tap that asks for the picker: read it while the sheet is coming up
        XCTAssertTrue(waitForSelection("none", timeout: 3),
                      "the selected piece is let go before the picker covers the editor (sel=\(selection()))")
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "the add flow still opens the picker")
    }

    func closePicker() {
        let close = app.buttons["closePicker"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the picker has its close button")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "the picker closes again")
    }

    // MARK: tests

    /// A cut is selected (its tool row is up: Split, Speed/Volume, Delete), then the + is tapped.
    func testAddingVideosLetsGoOfTheSelectedCutFirst() {
        waitForTimeline()
        point(width * 0.3).tap()                                   // tap the picture track: the cut under it is selected
        XCTAssertTrue(waitForSelection("cut"), "tapping the timeline selects the cut (sel=\(selection()))")
        XCTAssertTrue(app.buttons["Split"].firstMatch.exists, "the clip tool row is up")

        tapAddVideosAndWaitForPicker()
        closePicker()

        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 10),
                      "the plain tool row is back — nothing is selected any more")
        XCTAssertEqual(selection(), "none", "the selection stays cleared after the add flow")
    }

    /// A subtitle is selected (its own tool row: Subtitle, Delete), then the + is tapped.
    func testAddingVideosLetsGoOfTheSelectedSubtitleFirst() {
        waitForTimeline()
        app.buttons["Text"].firstMatch.tap()
        let add = app.buttons["Add subtitle"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "the Text menu offers Add subtitle")
        add.tap()
        XCTAssertTrue(waitForSelection("subtitle"), "the new subtitle is selected (sel=\(selection()))")
        XCTAssertTrue(app.buttons["Subtitle"].firstMatch.exists, "the subtitle tool row is up")

        tapAddVideosAndWaitForPicker()
        closePicker()

        XCTAssertTrue(app.buttons["Text"].firstMatch.waitForExistence(timeout: 10),
                      "the plain tool row is back — the subtitle was let go")
        XCTAssertEqual(selection(), "none")
    }

    /// The overlay menu: a selected subtitle is let go as the album picker opens, and the picker still opens.
    func testAddOverlayLetsGoOfTheSelectedSubtitleFirst() {
        waitForTimeline()
        app.buttons["Text"].firstMatch.tap()
        let add = app.buttons["Add subtitle"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(waitForSelection("subtitle"))

        // the subtitle sheet is dismissed by its Done button, which also leaves the clip row (leaveClipTools)
        app.buttons["Subtitle"].firstMatch.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the subtitle sheet opens")
        app.buttons["applySubtitle"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Done closes the subtitle sheet")
        XCTAssertTrue(app.buttons["insertMenu"].firstMatch.waitForExistence(timeout: 10))

        app.buttons["insertMenu"].firstMatch.tap()
        let overlay = app.buttons["Add overlay video…"].firstMatch
        XCTAssertTrue(overlay.waitForExistence(timeout: 5))
        overlay.tap()
        XCTAssertTrue(waitForSelection("none", timeout: 3), "the overlay picker starts with nothing selected (sel=\(selection()))")
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "the overlay picker opens")
        closePicker()
        XCTAssertTrue(app.buttons["Overlay"].firstMatch.waitForExistence(timeout: 10))
    }
}
