import XCTest

/// The iPad arrangement (a wide window): the property panel beside the preview in landscape and under the tools in
/// portrait, and the hardware keyboard's shortcuts. The layout tests skip on a phone; the keyboard test runs anywhere a
/// hardware keyboard can be simulated. Screenshots go to `SHOT_DIR` when it is set (`TEST_RUNNER_SHOT_DIR=…`).
final class iPadModeUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro"]
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    var timeline: XCUIElement { app.descendants(matching: .any)["timeline"].firstMatch }
    var cutlist: XCUIElement { app.descendants(matching: .any)["cutlist"].firstMatch }

    func value(_ key: String) -> String {
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == key { return kv[1] }
        }
        return ""
    }
    var cutCount: Int { value("cuts").split(separator: ",").count }
    var playhead: Double { Double(value("playhead")) ?? -1 }

    func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if condition() { return true }; Thread.sleep(forTimeInterval: 0.2) }
        return condition()
    }

    func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func launchEditor(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        app.launch()
        if !timeline.waitForExistence(timeout: 90) { shot("fail-launch-\(name.filter(\.isLetter))") }
        XCTAssertTrue(timeline.exists, "the editor never appeared")
        XCTAssertTrue(cutlist.waitForExistence(timeout: 10))
    }

    /// Selects the cut under the playhead's left side until its row (with Clip) is up.
    func selectCut() {
        let clip = app.buttons["Clip"]
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) {
            timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).tap()
        }
        XCTAssertTrue(clip.exists, "a cut is selected: \(cutlist.label)")
    }

    func testLandscapePanelSitsBesideThePreview() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad layout")
        launchEditor(.landscapeLeft)
        // move into the film so the tap lands on a cut
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).press(forDuration: 0.05, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)))
        XCTAssertTrue(app.descendants(matching: .any)["panelEmpty"].waitForExistence(timeout: 5), "the empty panel is beside the preview")
        shot("ipad-landscape-editor")
        selectCut()
        app.buttons["Clip"].tap()
        XCTAssertTrue(app.buttons["speedPicker"].waitForExistence(timeout: 10), "the clip settings open in the panel")
        let preview = app.descendants(matching: .any)["preview"].firstMatch
        XCTAssertTrue(preview.exists)
        XCTAssertFalse(preview.frame.intersects(app.buttons["speedPicker"].frame), "the panel does not cover the preview")
        XCTAssertTrue(app.buttons["Split"].isHittable, "the tools stay usable while the panel is open")
        shot("ipad-landscape-clip-panel")
        app.buttons["panelClose"].tap()
        XCTAssertTrue(waitFor { !self.app.buttons["speedPicker"].exists }, "the panel closes")
    }

    func testPortraitPanelOpensUnderTheTools() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad layout")
        launchEditor(.portrait)
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).press(forDuration: 0.05, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)))
        shot("ipad-portrait-editor")
        selectCut()
        app.buttons["lookTool"].tap()
        XCTAssertTrue(app.buttons["panelClose"].waitForExistence(timeout: 10), "the filter panel opens: \(cutlist.label)")
        let preview = app.descendants(matching: .any)["preview"].firstMatch
        XCTAssertLessThan(preview.frame.maxY, app.buttons["panelClose"].frame.minY, "the panel sits under the preview")
        shot("ipad-portrait-filter-panel")
        app.buttons["panelClose"].tap()
        XCTAssertTrue(waitFor { !self.app.buttons["panelClose"].exists }, "the panel closes")
    }

    func testKeyboardShortcuts() throws {
        launchEditor(.portrait)
        let play = app.buttons["playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        let start = playhead
        // ⇧→ one second, → one frame
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .shift)
        XCTAssertTrue(waitFor { self.playhead > start + 0.5 }, "⇧→ moves about a second: \(cutlist.label)")
        let afterSecond = playhead
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(waitFor { self.playhead > afterSecond && self.playhead - afterSecond < 0.2 }, "→ moves one frame: \(cutlist.label)")
        // ⌘B splits at the playhead, ⌘Z takes it back, ⇧⌘Z does it again
        let cuts = cutCount
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.cutCount == cuts + 1 }, "⌘B splits: \(cutlist.label)")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.cutCount == cuts }, "⌘Z undoes the split: \(cutlist.label)")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(waitFor { self.cutCount == cuts + 1 }, "⇧⌘Z redoes it: \(cutlist.label)")
        // ⌘D duplicates the selected cut (Split left the new piece selected)
        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.cutCount == cuts + 2 }, "⌘D duplicates: \(cutlist.label)")
        // Delete and Esc are not checked here: XCUITest's Delete and Escape keys never reach the app on the simulator
        // (not even ⌘⌫ through the menu, while ⌘B and ⌘D do), so they wait for a real keyboard (test.md H3)
        // Space plays and pauses
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(waitFor { play.label == "Pause" }, "Space plays")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(waitFor { play.label == "Play" }, "Space pauses")
    }
}
