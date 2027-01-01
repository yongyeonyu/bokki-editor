import XCTest

/// Dragging the yellow ends of a selected subtitle, overlay or sound changes its length at once, and the end stays under
/// the finger (owner, 2026-12-03: "자막 길이 조정이 안 되는데? 오버레이랑 뮤직도"). One launch per kind.
final class LayerTrimUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws { continueAfterFailure = false }

    var timeline: XCUIElement { app.descendants(matching: .any)["timeline"].firstMatch }
    var cutlist: XCUIElement { app.descendants(matching: .any)["cutlist"].firstMatch }

    func field(_ name: String) -> String {
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == name { return kv[1] }
        }
        return ""
    }

    /// Start and end (timeline seconds) of the only piece of a kind.
    func range(_ key: String) -> (start: Double, end: Double)? {
        let text = field(key)
        if key == "subs" { let p = text.split(separator: "-").compactMap { Double($0) }; return p.count == 2 ? (p[0], p[1]) : nil }
        let p = text.split(separator: "+").compactMap { Double($0) }
        return p.count == 2 ? (p[0], p[0] + p[1]) : nil
    }

    func run(layer: String, key: String, lane: String, kind: String) {
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-layers=\(layer)"]
        app.launch()
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline && range(key) == nil { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertNotNil(range(key), "no piece: \(cutlist.label)")
        Thread.sleep(forTimeInterval: 2)
        app.goToEditorPage(kind == "subtitle" ? "captions" : kind == "audio" ? "sound" : "finish")
        let row = app.descendants(matching: .any)[lane].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(lane) is not shown")

        let pps = Double(field("pps")) ?? 0
        let width = Double(timeline.frame.width)
        func x(_ seconds: Double) -> Double { width / 2 + (seconds - (Double(field("playhead")) ?? 0)) * pps }
        func at(_ px: Double) -> XCUICoordinate {
            app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: Double(timeline.frame.minX) + px, dy: Double(row.frame.midY)))
        }
        func drag(_ from: Double, _ to: Double) {
            at(from).press(forDuration: 0.05, thenDragTo: at(to), withVelocity: .slow, thenHoldForDuration: 0.2)
            Thread.sleep(forTimeInterval: 1)
        }

        // select it with a tap on the part that is on screen
        let first = range(key)!
        at((max(x(first.start), 0) + min(x(first.end), width)) / 2).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(field("sel"), kind, cutlist.label)

        // the start, dragged right: shorter, the end stays, the film does not move
        let playhead = field("playhead")
        let startFinger = x(first.start) + 14
        drag(x(first.start), startFinger + 10)
        let second = range(key)!
        XCTAssertEqual(field("playhead"), playhead, "the film moved instead: \(cutlist.label)")
        XCTAssertGreaterThan(second.start, first.start + 0.1, "the start did not move: \(cutlist.label)")
        XCTAssertEqual(second.end, first.end, accuracy: 0.02, cutlist.label)

        // the end: longer for a subtitle, shorter for a piece that is at its source's end or off the screen
        var end = x(second.end), from = end
        if end > width - 20 {
            // bring the end on screen: an empty drag on the ruler side is a scrub, so use the strip
            let strip = timeline.coordinate(withNormalizedOffset: .zero)
            for _ in 0..<12 where x(range(key)!.end) > width - 30 {
                strip.withOffset(CGVector(dx: width * 0.8, dy: Double(timeline.frame.height) / 2))
                    .press(forDuration: 0.05, thenDragTo: strip.withOffset(CGVector(dx: width * 0.4, dy: Double(timeline.frame.height) / 2)))
                Thread.sleep(forTimeInterval: 0.7)
            }
            end = x(range(key)!.end); from = end
            if field("sel") != kind { at(end - 40).tap(); Thread.sleep(forTimeInterval: 1) }
            XCTAssertEqual(field("sel"), kind, cutlist.label)
        }
        let by: Double = key == "subs" ? 60 : -60
        let before = range(key)!, still = field("playhead")
        drag(from, from + by)
        let after = range(key)!
        XCTAssertEqual(field("playhead"), still, "the film moved instead: \(cutlist.label)")
        XCTAssertEqual(after.start, before.start, accuracy: 0.02, cutlist.label)
        // within the magnet's hold (16 pt) of the finger
        XCTAssertEqual(x(after.end), from + by, accuracy: 20, "before \(before) after \(after): \(cutlist.label)")
    }

    func testSubtitleEndsTrim() { run(layer: "sub", key: "subs", lane: "lane-subtitle-0", kind: "subtitle") }
    func testOverlayEndsTrim() { run(layer: "pip", key: "ovs", lane: "lane-overlay-0", kind: "overlay") }
    func testSoundEndsTrim() { run(layer: "music", key: "aus", lane: "lane-audio-0", kind: "audio") }
}
