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

    /// A point on the picture track a little left of the playhead, but always inside the film. A fixed 30 % misses the
    /// film whenever the playhead is near 0: the film then starts at the middle of the timeline (test.md 2-2).
    func cutPoint() -> XCUICoordinate {
        var pps = 0.0, playhead = 0.0, total = 0.0
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2, let v = Double(kv[1]) else { continue }
            if kv[0] == "pps" { pps = v } else if kv[0] == "playhead" { playhead = v } else if kv[0] == "total" { total = v }
        }
        guard pps > 0, total > 0 else { return point(width * 0.3) }
        let target = min(max(playhead - 0.2 * width / pps, min(0.2, total / 2)), total - 0.05)
        return point(width / 2 + (target - playhead) * pps)
    }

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
        cutPoint().tap()                                   // tap the picture track: the cut under it is selected
        XCTAssertTrue(waitForSelection("cut"), "tapping the timeline selects the cut: \(cutlist.label)")
        XCTAssertTrue(app.buttons["Transition"].firstMatch.exists, "the clip tool row is up")

        tapAddVideosAndWaitForPicker()
        closePicker()

        XCTAssertTrue(app.buttons["mediaTool"].firstMatch.waitForExistence(timeout: 10),
                      "the plain tool row is back — nothing is selected any more")
        XCTAssertEqual(selection(), "none", "the selection stays cleared after the add flow")
    }

    /// A subtitle is selected (its own tool row: Subtitle, Delete), then the + is tapped.
    func testAddingVideosLetsGoOfTheSelectedSubtitleFirst() {
        waitForTimeline()
        // Text on the main row adds a subtitle at the playhead; it becomes selected and its tool row offers the sheet
        app.goToEditorPage("captions")
        let add = app.buttons["Text"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the main row offers Text")
        add.tap()
        XCTAssertTrue(waitForSelection("subtitle"), "the new subtitle is selected (sel=\(selection()))")
        XCTAssertTrue(app.buttons["Subtitle"].firstMatch.exists, "the subtitle tool row is up")
        XCTAssertFalse(app.buttons["addVideosTile"].exists)
        app.goToEditorPage("cuts")
        XCTAssertTrue(waitForSelection("none"), cutlist.label)

        tapAddVideosAndWaitForPicker()
        closePicker()

        XCTAssertTrue(app.buttons["mediaTool"].firstMatch.waitForExistence(timeout: 10),
                      "the plain tool row is back — the subtitle was let go")
        XCTAssertEqual(selection(), "none")
    }

    /// The overlay menu: a selected subtitle is let go as the album picker opens, and the picker still opens.
    func testAddOverlayLetsGoOfTheSelectedSubtitleFirst() {
        waitForTimeline()
        // Text on the main row adds a subtitle at the playhead; it becomes selected and its tool row offers the sheet
        app.goToEditorPage("captions")
        let add = app.buttons["Text"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the main row offers Text")
        add.tap()
        XCTAssertTrue(waitForSelection("subtitle"))

        // the subtitle sheet is dismissed by its Done button, which also leaves the clip row (leaveClipTools)
        app.buttons["Subtitle"].firstMatch.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the subtitle sheet opens")
        app.buttons["applySubtitle"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Done closes the subtitle sheet")
        app.goToEditorPage("finish")
        XCTAssertTrue(waitForSelection("none"), cutlist.label)

        let overlay = app.buttons["decorOverlay"].firstMatch
        XCTAssertTrue(overlay.waitForExistence(timeout: 5))
        overlay.tap()
        XCTAssertTrue(waitForSelection("none", timeout: 3), "the overlay picker starts with nothing selected (sel=\(selection()))")
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "the overlay picker opens")
        closePicker()
        XCTAssertTrue(app.buttons["decorOverlay"].firstMatch.waitForExistence(timeout: 10))
    }

    /// The main row's own tabs, pressed with nothing selected: the funnel must not swallow them. (With a piece selected
    /// there is no main row at all — `clipTools` swaps it for the piece's row — so this is the only state in which the
    /// Audio tab exists, and the release it does is a no-op there.)
    func testAudioTabStillOpensItsMenuWithNothingSelected() {
        waitForTimeline()
        XCTAssertEqual(selection(), "none", "nothing is selected at launch")

        app.goToEditorPage("sound")
        app.buttons["Music"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add music from Files…"].firstMatch.waitForExistence(timeout: 10),
                      "Music opens its menu")
        XCTAssertEqual(selection(), "none", "with nothing to release, the funnel leaves the state alone")
    }

    /// The + pills on the empty lanes — the music note on the sound row, the squares on the overlay row — pressed while
    /// a cut is selected. This is the path from the report: the pill asked for a video and the picker came up over an
    /// editor that still had the cut selected, because the release happened in the view's reaction to `showAlbumForEmpty`
    /// rather than at the tap. The release now happens inside `insertEmptySegment`, in the same turn as the tap.
    func testEmptyLanePillsLetGoOfTheSelectedCutFirst() {
        waitForTimeline()
        for lane in ["audio"] {                                             // an empty overlay row is not drawn any more
            cutPoint().tap()                                        // select the cut under the playhead
            XCTAssertTrue(waitForSelection("cut"), "\(lane): the cut is selected: \(cutlist.label)")

            app.goToEditorPage("sound")
            XCTAssertTrue(waitForSelection("none"), cutlist.label)
            let pill = app.buttons["emptySegment-\(lane)"].firstMatch
            XCTAssertTrue(pill.waitForExistence(timeout: 10), "\(lane): the empty lane offers its +")
            pill.tap()
            // Switching modes cleared the cut. The first tap only selects the stretch.
            XCTAssertTrue(waitForSelection("empty", timeout: 3),
                          "\(lane): after switching modes, the first tap selects the stretch (\(cutlist.label))")
            let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
            XCTAssertFalse(cells.firstMatch.waitForExistence(timeout: 2), "\(lane): nothing opens on the first tap")
            pill.tap()
            XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "\(lane): the second tap opens the picker")
            closePicker()
            XCTAssertTrue(app.buttons["clipSound"].firstMatch.waitForExistence(timeout: 10),
                          "\(lane): the plain tool row is back")
        }
    }

    /// The subtitle lane's + adds a cue at once (no picker): the cut is let go and the new cue takes the selection.
    func testEmptySubtitlePillReplacesTheSelectedCut() {
        waitForTimeline()
        cutPoint().tap()
        XCTAssertTrue(waitForSelection("cut"), "the cut under the playhead is selected (sel=\(selection()))")

        app.goToEditorPage("captions")
        XCTAssertTrue(waitForSelection("none"), cutlist.label)
        let pill = app.buttons["emptySegment-subtitle"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "the empty subtitle lane offers its +")
        pill.tap()
        XCTAssertTrue(waitForSelection("empty"), "after switching modes, the first tap selects the stretch (\(cutlist.label))")
        XCTAssertFalse(app.descendants(matching: .any)["subtitleText"].firstMatch.waitForExistence(timeout: 2), "and opens nothing")
        pill.tap()
        XCTAssertTrue(waitForSelection("subtitle"), "the second tap adds a cue that takes the selection (sel=\(selection()))")
        XCTAssertTrue(app.descendants(matching: .any)["subtitleText"].firstMatch.waitForExistence(timeout: 10),
                      "and its text editor opens")
    }
}


extension XCUIApplication {
    /// Use the visible dial, including the wrap from Cuts to Color. Never write app state.
    func goToEditorPage(_ destination: String) {
        let modes = ["cuts", "captions", "finish", "sound", "color"]
        let probe = descendants(matching: .any)["cutlist"].firstMatch
        guard probe.waitForExistence(timeout: 15),
              let current = modes.firstIndex(where: { probe.label.contains(";page=" + $0 + ";") }),
              let target = modes.firstIndex(of: destination) else {
            return XCTFail("Missing editor mode for \(destination): \(probe.debugDescription)")
        }
        var index = current
        let delta = (target - index + modes.count) % modes.count
        let stride = delta <= modes.count / 2 ? 1 : modes.count - 1
        while index != target {
            index = (index + stride) % modes.count
            let item = buttons["page-" + modes[index]].firstMatch
            guard item.waitForExistence(timeout: 12),
                  item.wait(for: \.isEnabled, toEqual: true, timeout: 20),
                  item.wait(for: \.isHittable, toEqual: true, timeout: 12) else {
                return XCTFail("Dial cannot reach \(modes[index]): \(probe.label)")
            }
            item.tap()
            XCTAssertTrue(item.wait(for: \.isSelected, toEqual: true, timeout: 10), probe.label)
        }
        XCTAssertTrue(probe.label.contains(";page=" + destination + ";"), probe.label)
    }
}
