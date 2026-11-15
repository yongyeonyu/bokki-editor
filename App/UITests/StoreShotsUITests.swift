import XCTest

/// Walks the real app through the App Store screenshots: pick the videos, join them, cut, add a dissolve, text and
/// music, and export. Each step leaves a full-screen screenshot as an attachment named "<lang>-<n>-<what>"; the
/// marketing frames are made from those outside the app.
///
/// Not a test of anything: it runs only when asked (`SHOT_LANG` set, through `TEST_RUNNER_SHOT_LANG=en|ko`), in a
/// simulator whose Photos holds the store clips and whose Files holds "Summer Day.m4a".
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
        // 1. the album, five videos picked in the order they will play
        let first = app.descendants(matching: .any)["addFirstVideos"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 60))
        first.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        // the six 5-second store clips, newest first in the album (movies saved by earlier runs are longer); picked
        // oldest first, which is the order the day happened in
        var clips: [XCUIElement] = []
        for i in 0..<cells.count where cells.element(boundBy: i).label.hasSuffix("0:05") { clips.append(cells.element(boundBy: i)) }
        XCTAssertEqual(clips.count, 6, "the six store clips are in Photos")
        for cell in clips.reversed() { cell.tap(); Thread.sleep(forTimeInterval: 0.5) }
        shot("1-pick")

        // 2. joined: the editor with every video as a tile above the timeline
        app.buttons["mergeVideos"].tap()
        let start = button("Start", "시작")
        if start.waitForExistence(timeout: 20) {
            let mp4 = app.buttons["MP4"].firstMatch
            if mp4.exists { mp4.tap() }
            start.tap()
        }
        XCTAssertTrue(timeline.waitForExistence(timeout: 90))
        // all six joined before the picture (a busy simulator can take a while to load them)
        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        func joined() -> Int {
            cutlist.label.split(separator: ";").first { $0.hasPrefix("order=") }?.dropFirst("order=".count).split(separator: ",").count ?? 0
        }
        let loaded = Date().addingTimeInterval(120)
        while Date() < loaded && joined() < 6 { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(joined(), 6, "the six clips are joined")
        Thread.sleep(forTimeInterval: 4)
        let width = Double(timeline.frame.width)
        timeline.pinch(withScale: 2.2, velocity: 2)                                            // closer, so the cuts read
        Thread.sleep(forTimeInterval: 0.8)
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.6))           // into the first video
        Thread.sleep(forTimeInterval: 1)
        shot("2-joined")

        // 3. a cut: split at the playhead, then the piece after it picked with its tools
        button("Split", "분할").tap()
        Thread.sleep(forTimeInterval: 0.6)
        // a tap toggles the selection; in the simulator it sometimes lands twice, so tap until the tools stay up
        for _ in 0..<6 where !button("Transition", "전환").exists {
            point(width * 0.6).tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertTrue(button("Transition", "전환").exists)
        shot("3-cut")


        app.buttons[t("Back", "뒤로")].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.6)

        // 6, 7. exported as MP4 for the TV, right after the cut: nothing is re-encoded, so it is a copy and fast
        button("Export", "내보내기").tap()
        let container = app.descendants(matching: .any)["outputContainer"].firstMatch
        if container.waitForExistence(timeout: 10) { container.buttons["MP4"].tap() }
        shot("6-export-options")
        app.buttons["startExport"].tap()
        let facts = app.descendants(matching: .any)["exportFacts"].firstMatch
        XCTAssertTrue(facts.waitForExistence(timeout: 480), "the export finishes")
        // the first save asks for notifications; the prompt is the system's, not the app's, and is not in the picture
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let prompt = springboard.alerts.firstMatch
        if prompt.waitForExistence(timeout: 4) { prompt.buttons.element(boundBy: 0).tap() }
        shot("7-done")
        let ok = app.buttons[t("OK", "확인")].firstMatch
        if ok.waitForExistence(timeout: 5) { ok.tap() }
        Thread.sleep(forTimeInterval: 1)

        // 4. music from Files and a line of text (before the dissolve: the simulator cannot draw a preview with one)
        button("Music", "음악").tap()
        button("Add music from Files…", "파일 앱에서 음악 추가…").tap()
        let song = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Summer Day'")).firstMatch
        if !song.waitForExistence(timeout: 8) {
            for name in ["Browse", "둘러보기"] where app.buttons[name].exists { app.buttons[name].tap() }
            for name in ["On My iPhone", "나의 iPhone", "iPhone에"] {
                let place = app.descendants(matching: .any)[name].firstMatch
                if place.waitForExistence(timeout: 3) { place.tap(); break }
            }
        }
        XCTAssertTrue(song.waitForExistence(timeout: 15), "the music file is in Files")
        song.tap()
        let open = app.buttons[t("Open", "열기")].firstMatch
        if open.waitForExistence(timeout: 3) { open.tap() }
        Thread.sleep(forTimeInterval: 2)
        let back = app.buttons[t("Back", "뒤로")].firstMatch
        if back.waitForExistence(timeout: 5) { back.tap() }

        button("Text", "텍스트").tap()
        button("Subtitle", "자막").tap()
        let field = app.descendants(matching: .any)["subtitleText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))      // the placeholder text goes
        field.typeText(t("Summer by the sea", "우리 가족 여름 바다"))
        // applied and closed; a busy simulator sometimes drops the tap, so it is tapped until the editor is gone
        for _ in 0..<5 where field.exists {
            app.buttons["applySubtitle"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertFalse(field.exists, "the subtitle editor closed")
        if back.waitForExistence(timeout: 3) { back.tap() }
        shot("4-text-music")

        // 5. a dissolve into the next piece: the sheet is the picture, and it is cancelled
        for _ in 0..<6 where !button("Transition", "전환").exists {
            point(width * 0.6).tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        button("Transition", "전환").tap()
        XCTAssertTrue(app.buttons["applyDissolve"].firstMatch.waitForExistence(timeout: 10))
        shot("5-dissolve")
        button("Cancel", "취소").tap()
        Thread.sleep(forTimeInterval: 0.8)
        if back.waitForExistence(timeout: 3) { back.tap() }

    }
}
