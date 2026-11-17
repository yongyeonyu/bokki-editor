import XCTest

/// Walks the real app through the App Store screenshots: pick the videos, join them, cut, add a dissolve, text and
/// music, and export. Each step leaves a full-screen screenshot as an attachment named "<lang>-<n>-<what>"; the
/// marketing frames are made from those outside the app.
///
/// Not a test of anything: it runs only when asked (`SHOT_LANG` set, through `TEST_RUNNER_SHOT_LANG=en|ko`), in a
/// simulator; the videos are the six bundled samples ("Try with sample videos"), so nothing has to be prepared.
final class StoreShotsUITests: XCTestCase {
    var app: XCUIApplication!
    var lang = "en"

    override func setUpWithError() throws {
        guard let wanted = ProcessInfo.processInfo.environment["SHOT_LANG"] else { throw XCTSkip("store screenshots run only with SHOT_LANG") }
        lang = wanted
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", lang, "-ui-test", "-pro"]
        app.launch()
    }

    func t(_ en: String, _ ko: String) -> String { lang == "ko" ? ko : en }

    func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)                                      // let animations and thumbnails settle
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(lang)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    var timeline: XCUIElement { app.descendants(matching: .any)["timeline"].firstMatch }
    func button(_ en: String, _ ko: String) -> XCUIElement { app.buttons[t(en, ko)].firstMatch }

    /// A point on the picture lane of the timeline, x points from its left edge (the lane is level with the + tile at
    /// its end; the middle of the timeline is the empty music lane, whose + would take the touch).
    func point(_ x: Double) -> XCUICoordinate {
        let plus = app.buttons["addVideosTile"].firstMatch
        let y = plus.exists ? plus.frame.midY - timeline.frame.minY : timeline.frame.height * 0.3
        return timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func testStoreScreenshots() throws {
        // 1. the first screen: add your own videos, or try the six bundled samples (no store clips needed)
        let samples = app.descendants(matching: .any)["trySamples"].firstMatch
        XCTAssertTrue(samples.waitForExistence(timeout: 60), "the empty first screen")
        shot("1-start")

        // 2. the samples joined: every video in one timeline
        samples.tap()
        // the first run asks for Photos access to add the samples; the prompt is the system's
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let access = springboard.alerts.firstMatch
        if access.waitForExistence(timeout: 5) { access.buttons.element(boundBy: access.buttons.count > 1 ? 1 : 0).tap() }
        XCTAssertTrue(timeline.waitForExistence(timeout: 120))
        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        func joined() -> Int {
            cutlist.label.split(separator: ";").first { $0.hasPrefix("order=") }?.dropFirst("order=".count).split(separator: ",").count ?? 0
        }
        let loaded = Date().addingTimeInterval(180)
        while Date() < loaded && joined() < 6 { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(joined(), 6, "the six samples are joined")
        Thread.sleep(forTimeInterval: 4)
        let width = Double(timeline.frame.width)
        timeline.pinch(withScale: 2.2, velocity: 2)                                            // closer, so the cuts read
        Thread.sleep(forTimeInterval: 0.8)
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.6))           // into the first video
        Thread.sleep(forTimeInterval: 1)
        shot("2-joined")

        // 3. a cut: split at the playhead, then the piece after it picked with its own row
        button("Split", "분할").tap()
        Thread.sleep(forTimeInterval: 0.6)
        let clip = button("Clip", "클립")
        for _ in 0..<6 where !clip.waitForExistence(timeout: 2) { point(width * 0.6).tap() }
        XCTAssertTrue(clip.exists, "the piece is selected")
        shot("3-cut")

        // 4. a speed curve: the clip panel, Curve, the Montage preset
        clip.tap()
        let curve = app.buttons["speedCurveMode"].firstMatch
        XCTAssertTrue(curve.waitForExistence(timeout: 10), "the clip panel opens")
        curve.tap()
        let montage = app.buttons["curvePreset-montage"].firstMatch
        if montage.waitForExistence(timeout: 5) { montage.tap() }
        Thread.sleep(forTimeInterval: 1)
        shot("4-speed")
        button("Cancel", "취소").tap()
        Thread.sleep(forTimeInterval: 1)

        // 5. a transition into the next piece: the tiles are the picture, then it is cancelled
        let transition = button("Transition", "전환")
        for _ in 0..<6 where !transition.waitForExistence(timeout: 2) { point(width * 0.6).tap() }
        transition.tap()
        XCTAssertTrue(app.buttons["applyDissolve"].firstMatch.waitForExistence(timeout: 10))
        let wipe = app.buttons["transition-zoomIn"].firstMatch
        if wipe.exists { wipe.tap() }
        Thread.sleep(forTimeInterval: 0.8)
        shot("5-transition")
        button("Cancel", "취소").tap()
        Thread.sleep(forTimeInterval: 0.8)
        let back = app.buttons[t("Back", "뒤로")].firstMatch
        if back.waitForExistence(timeout: 3) { back.tap() }

        // 6. a title: Text on the main row adds one at the playhead, typed in its own small sheet
        button("Text", "자막 추가").tap()
        let subtitleTool = button("Subtitle", "자막")
        XCTAssertTrue(subtitleTool.waitForExistence(timeout: 10))
        subtitleTool.tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        // the placeholder text goes: select all and type over it, checked, because arrow keys get lost under load
        let title = t("Summer by the sea", "우리 가족 여름 바다")
        for _ in 0..<3 {
            field.typeKey("a", modifierFlags: .command)
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            field.typeText(title)
            if (field.value as? String) == title { break }
        }
        XCTAssertEqual(field.value as? String, title, "only the title is in the field")
        for _ in 0..<5 where field.exists {
            app.buttons["applySubtitle"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertFalse(field.exists, "the subtitle editor closed")
        if back.waitForExistence(timeout: 3) { back.tap() }
        Thread.sleep(forTimeInterval: 1)
        shot("6-text")

        // 7. exported as MP4 for the TV
        button("Export", "내보내기").tap()
        // the second of the three ways to save: an MP4 for the TV
        let tv = app.buttons["exportChoice-tv"].firstMatch
        XCTAssertTrue(tv.waitForExistence(timeout: 10), "the export sheet offers the TV choice")
        tv.tap()
        app.buttons["startExport"].tap()
        let facts = app.descendants(matching: .any)["exportFacts"].firstMatch
        XCTAssertTrue(facts.waitForExistence(timeout: 600), "the export finishes")
        let prompt = springboard.alerts.firstMatch
        if prompt.waitForExistence(timeout: 4) { prompt.buttons.element(boundBy: 0).tap() }
        shot("7-done")
    }
}
