import XCTest

/// Drives the real timeline with real touches (drag, tap, long press, pinch) through the simulator.
/// State is read back from two accessibility elements: "timeline" (value = playhead/cut summary) and the
/// test-only "cutlist" (exact cut boundaries and zoom), rendered only with the `-ui-test` launch argument.
final class TimelineGestureUITests: XCTestCase {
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

    struct State { var cuts: [(Double, Double, Bool)]; var pps: Double; var playhead: Double; var total: Double; var mode = ""; var clip = -1 }

    func state() -> State {
        let text = cutlist.label
        // format: "pps=48.3;playhead=2.07;cuts=0.000-2.052,2.052-4.252x,..."
        var pps = 0.0, playhead = 0.0, total = 0.0, mode = "", clip = -1
        var cuts: [(Double, Double, Bool)] = []
        for part in text.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "pps": pps = Double(kv[1]) ?? 0
            case "playhead": playhead = Double(kv[1]) ?? 0
            case "total": total = Double(kv[1]) ?? 0
            case "mode": mode = kv[1]
            case "clip": clip = Int(kv[1]) ?? -1
            case "cuts":
                for c in kv[1].split(separator: ",") {
                    let deleted = c.hasSuffix("x")
                    let range = c.replacingOccurrences(of: "x", with: "").split(separator: "-").compactMap { Double($0) }
                    if range.count == 2 { cuts.append((range[0], range[1], deleted)) }
                }
            default: break
            }
        }
        return State(cuts: cuts, pps: pps, playhead: playhead, total: total, mode: mode, clip: clip)
    }

    func waitForTimeline() {
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        XCTAssertTrue(cutlist.waitForExistence(timeout: 10))
    }

    /// A point on the timeline at x points from its left edge (the playhead is at the middle).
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

    /// Split and Delete are on the main row and act on the cut under the playhead; a selected cut has them on its own row.
    func clipTools() {
        XCTAssertTrue(app.buttons["Split"].waitForExistence(timeout: 5), "the cut tools are shown")
    }

    func splitAtPlayhead() { clipTools(); app.buttons["Split"].tap() }

    /// Select exactly one available video. A slow Photos response must not lead to another tap.
    private func addOneVideo() {
        let available = app.buttons.matching(identifier: "asset-cell").matching(NSPredicate(format: "isEnabled == true")).firstMatch
        XCTAssertTrue(available.waitForExistence(timeout: 20), "the album has another video")
        available.tap()
        let add = app.buttons["mergeVideos"]
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        add.tap()
    }

    // MARK: tests

    /// A swipe moves the film at once. D is the finger landing (read under every gesture), S the first scrub. The finger
    /// rests 0.05 s and then has 10 points to travel before the touch counts as a drag, so a quarter of a second is ample;
    /// a gesture that waits for another one to give up would show here as most of a second.
    func testASwipeMovesTheTimelineWithoutWaiting() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.3), withVelocity: .fast, thenHoldForDuration: 0.2)
        let times = touchTimes(in: cutlist.label)
        guard let down = times["D"], let scrub = times["S"] else { return XCTFail("no touch was logged: \(times)") }
        XCTAssertLessThan(scrub - down, 0.25, "the timeline waited \(scrub - down) s before it followed the finger: \(cutlist.label)")
    }

    func testScrubSplitDeleteAndUndo() {
        waitForTimeline()
        let start = state()
        XCTAssertEqual(start.cuts.count, 1)
        // dragging the film left moves the playhead forward
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.4))
        let moved = state()
        XCTAssertGreaterThan(moved.playhead, start.playhead + 0.5, "scrub did not move the playhead")
        splitAtPlayhead()
        XCTAssertEqual(state().cuts.count, 2)
        clipTools()
        app.buttons["Delete"].tap()
        XCTAssertTrue(state().cuts.contains { $0.2 }, "a cut should be marked deleted")
        app.buttons["Undo"].tap()
        XCTAssertFalse(state().cuts.contains { $0.2 })
        app.buttons["Undo"].tap()
        XCTAssertEqual(state().cuts.count, 1)
    }

    func testTrimDraggingABoundaryHandle() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))   // somewhere inside the clip
        splitAtPlayhead()
        let before = state()
        XCTAssertEqual(before.cuts.count, 2)
        // select the LEFT cut by tapping it, then rest on its end handle (at the playhead, x = width / 2) and drag
        // it to the right. The rest is part of the gesture: a handle only trims once the finger has stayed on it
        // (TimelineInteraction.begin → pendingTrim), because a quick drag across a boundary has to scrub instead.
        cutPoint().tap()
        point(width * 0.5 - 2).press(forDuration: 0.7, thenDragTo: point(width * 0.5 + 60))
        let after = state()
        let delta = after.cuts[0].1 - before.cuts[0].1
        // real touchscreens add a few points of touch slop to a drag, so allow about 6 pt
        XCTAssertEqual(delta, 60 / before.pps, accuracy: 6 / before.pps + 0.05, "the boundary should follow the finger (frame-snapped)")
        XCTAssertEqual(after.cuts[1].0, after.cuts[0].1, accuracy: 1e-6, "neighbour moves with the shared boundary")
        XCTAssertEqual(after.cuts.last!.1, before.cuts.last!.1, accuracy: 1e-6, "total length unchanged")
    }

    /// A sped-up cut can take a dissolve: the bow tie appears at the boundary and the dissolve is set on the cut.
    func testDissolveCanBeSetOnASpedUpCut() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))        // playhead inside the clip
        splitAtPlayhead()
        // speed the right (last) cut to 2x: select it, open Clip, pick 2x. The tap goes half way between the playhead and the
        // end of the film: past the end there is the + that adds videos (after build 85), so a fixed 80 % can miss the cut.
        let s = state()
        let rightCut = min(width / 2 + max(s.total - s.playhead, 0) * s.pps / 2, width * 0.8)
        point(rightCut).tap()
        // Split on the main row leaves the new piece selected, and a tap on a selected cut lets it go: tap again then.
        if !app.buttons["Clip"].waitForExistence(timeout: 2) { point(rightCut).tap() }
        app.buttons["Clip"].tap()
        XCTAssertTrue(app.buttons["speedPicker"].waitForExistence(timeout: 10))
        app.buttons["speedPicker"].tap()
        XCTAssertTrue(app.buttons["2×"].waitForExistence(timeout: 5))
        app.buttons["2×"].tap()
        app.buttons["Done"].tap()
        // Done lets the cut go, and the bow ties are only drawn while a cut is selected: pick the sped-up cut again.
        // 2x halves the cut, so the middle of the old cut is now its far edge: measure again.
        let sped = state()
        let rightHalf = width / 2 + max(sped.total - sped.playhead, 0) * sped.pps / 2
        if !app.buttons["dissolveSpot"].firstMatch.waitForExistence(timeout: 3) { point(rightHalf).tap() }
        let spot = app.buttons["dissolveSpot"].firstMatch
        XCTAssertTrue(spot.waitForExistence(timeout: 10), "the boundary before a sped-up cut has a dissolve bow tie")
        spot.tap()
        XCTAssertTrue(app.buttons["applyDissolve"].waitForExistence(timeout: 10))
        app.buttons["applyDissolve"].tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !cutlist.label.contains("dissolves=0.5") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(cutlist.label.contains("dissolves=0.5"), "the dissolve is set on the boundary before the sped-up cut")
    }

    func testLongPressAndDragReordersACut() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))
        splitAtPlayhead()
        let before = state()
        let cutlistText0 = cutlist.label
        XCTAssertEqual(before.cuts.count, 2)
        // long press the left cut, drag it past the right cut
        // a real finger moves at human speed and rests a moment at the end; a teleporting drag can finish before the app saw it
        point(width * 0.3).press(forDuration: 0.8, thenDragTo: point(width * 0.95), withVelocity: .slow, thenHoldForDuration: 0.3)
        let after = state()
        XCTAssertEqual(after.cuts.count, 2)
        XCTAssertEqual(after.cuts[0].0, before.cuts[1].0, accuracy: 1e-6, "the right piece now comes first; before: \(cutlistText0) after: \(cutlist.label) width \(width)")
        XCTAssertEqual(after.cuts[1].0, before.cuts[0].0, accuracy: 1e-6)
    }

    /// A long press that lifts a cut and lets go without moving, then a quick swipe: the swipe moves the film. Before, the
    /// long press stayed armed into the next touch, and the swipe picked the cut up again (drawn blue) and moved it instead.
    func testASwipeAfterALongPressMovesTheFilmAndNotTheCut() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45), withVelocity: .slow, thenHoldForDuration: 0.2)
        splitAtPlayhead()
        XCTAssertEqual(state().cuts.count, 2, cutlist.label)
        point(width * 0.3).press(forDuration: 0.8)                     // lift the left cut and put it back down
        let before = state()
        XCTAssertEqual(before.cuts.count, 2)
        point(width * 0.85).press(forDuration: 0.05, thenDragTo: point(width * 0.1), withVelocity: .fast, thenHoldForDuration: 0.2)
        let after = state()
        XCTAssertEqual(after.cuts[0].0, before.cuts[0].0, accuracy: 1e-6, "the cuts keep their order: \(cutlist.label)")
        XCTAssertGreaterThan(after.playhead, before.playhead + 0.5, "the swipe moved the film: \(cutlist.label)")
    }

    func testSpeedAdjustShortensTheTimelineAndUndoRestoresIt() {
        waitForTimeline()
        // select the cut; a busy simulator sometimes drops the tap, so it is tapped until the clip row is up
        let clip = app.buttons["Clip"]
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) { cutPoint().tap() }
        XCTAssertTrue(clip.exists, "the cut is selected and its row offers Clip: \(cutlist.label)")
        let before = state().total
        clip.tap()
        XCTAssertTrue(app.buttons["speedPicker"].waitForExistence(timeout: 10))
        app.buttons["speedPicker"].tap()
        XCTAssertTrue(app.buttons["2×"].waitForExistence(timeout: 5))
        app.buttons["2×"].tap()
        app.buttons["Done"].tap()
        XCTAssertEqual(state().total, before / 2, accuracy: 0.05, "2x speed should halve the timeline length")
        // the sheet is still sliding away for a moment: tap Undo once it can be hit and is enabled
        let undo = app.buttons["Undo"]
        let ready = NSPredicate(format: "isEnabled == true AND isHittable == true")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: ready, evaluatedWith: undo)], timeout: 5), .completed, "Undo is available right after Done")
        undo.tap()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && abs(state().total - before) > 0.001 { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(state().total, before, accuracy: 0.001)
    }

    /// The probe's value for `key` ("tl", "tlready", …).
    func probe(_ key: String) -> String {
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == key { return kv[1] }
        }
        return ""
    }

    func testTimelapseShortensTheTimelineAndUndoRestoresIt() {
        waitForTimeline()
        let clip = app.buttons["Clip"]
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) { cutPoint().tap() }
        XCTAssertTrue(clip.exists, "the cut is selected: \(cutlist.label)")
        let before = state().total
        let cutLength = state().cuts.first.map { $0.1 - $0.0 } ?? 0
        let tool = app.buttons["timelapseTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 5), "the clip row offers Timelapse")
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "timelapseTool").firstMatch.swipeLeft() }
        tool.tap()
        XCTAssertTrue(app.buttons["tlInterval-1"].waitForExistence(timeout: 10), "the timelapse panel opened")
        app.buttons["tlInterval-1"].tap()
        app.buttons["tlRate-30"].tap()
        app.buttons["tlApply"].tap()
        // one picture a second at 30 fps: the first cut is 30 times shorter
        let expected = before - cutLength + Double(Int(cutLength)) / 30
        // the clip is made in the simulator's software decoder, slow when the Mac is loaded (30 pictures: 43 s at load 40-55,
        // over 120 s at load 80-110, 2026-11-28)
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline && (abs(state().total - expected) > 0.05 || probe("tlready") != "Y") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertEqual(state().total, expected, accuracy: 0.05, "the timeline is shorter by the timelapse: \(cutlist.label)")
        XCTAssertTrue(probe("tl").hasPrefix("1/30"), "the cut is a 1 s, 30 fps timelapse: \(cutlist.label)")
        XCTAssertEqual(probe("tlready"), "Y", "the made clip plays in the preview: \(cutlist.label)")
        let undo = app.buttons["Undo"]
        let ready = NSPredicate(format: "isEnabled == true AND isHittable == true")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: ready, evaluatedWith: undo)], timeout: 10), .completed)
        undo.tap()
        let back = Date().addingTimeInterval(5)
        while Date() < back && abs(state().total - before) > 0.001 { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(state().total, before, accuracy: 0.001)
        XCTAssertFalse(probe("tl").contains("/"), "no timelapse after Undo: \(cutlist.label)")
    }

    /// The filter panel puts a look on the selected cut; the made clip then plays in the preview; Undo takes it off.
    func testLookAppliesToTheCutAndUndoRestoresIt() {
        waitForTimeline()
        let clip = app.buttons["Clip"]
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) { cutPoint().tap() }
        XCTAssertTrue(clip.exists, "the cut is selected: \(cutlist.label)")
        let before = state().total
        app.goToEditorPage("color")
        let tool = app.buttons["lookTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 5), "the Color page offers Filter")
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "lookTool").firstMatch.swipeLeft() }
        tool.tap()
        let tile = app.buttons["look-hanoi_90s"]
        XCTAssertTrue(app.buttons["lookNone"].waitForExistence(timeout: 10), "the filter panel opened")
        // Drag the horizontal strip, not the vertical panel containing it. Avoid skipping
        // over the target during deceleration on faster simulators.
        let strip = app.scrollViews["lookStrip"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        for _ in 0..<18 {
            if tile.exists && tile.isHittable { break }
            let from = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            let to = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(tile.isHittable, "Hanoi is in the row")
        tile.tap()
        app.buttons["lookApply"].tap()
        // the cut is re-encoded with the look in the simulator's software codec: slow when the Mac is loaded
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline && (!probe("look").hasPrefix("hanoi_90s@100") || probe("lookready") != "Y") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(probe("look").hasPrefix("hanoi_90s@100"), "the first cut has the look: \(cutlist.label)")
        XCTAssertEqual(probe("lookready"), "Y", "the made clip plays in the preview: \(cutlist.label)")
        XCTAssertEqual(state().total, before, accuracy: 0.001, "a filter does not change the length")
        app.goToEditorPage("cuts")
        // a split after the filter went on plays both pieces from the clip already made: nothing new to wait for
        // (making a clip takes 20 s or more here; the pieces must be ready well inside that)
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))
        splitAtPlayhead()
        let pieces = Date().addingTimeInterval(10)
        while Date() < pieces && (state().cuts.count != 2 || probe("lookready") != "Y") { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(state().cuts.count, 2, "the cut is split: \(cutlist.label)")
        XCTAssertTrue(probe("look").hasPrefix("hanoi_90s@100,hanoi_90s@100"), "both pieces keep the look: \(cutlist.label)")
        XCTAssertEqual(probe("lookready"), "Y", "both pieces play from the clip made before the split: \(cutlist.label)")
        let undo = app.buttons["Undo"]
        let ready = NSPredicate(format: "isEnabled == true AND isHittable == true")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: ready, evaluatedWith: undo)], timeout: 10), .completed)
        undo.tap()
        XCTAssertEqual(state().cuts.count, 1, "the split was undone")
        XCTAssertFalse(undo.isEnabled, "Cuts cannot undo a color edit")
        app.goToEditorPage("color")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: ready, evaluatedWith: undo)], timeout: 10), .completed)
        undo.tap()
        let back = Date().addingTimeInterval(5)
        while Date() < back && probe("look").contains("@") { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(probe("look").contains("@"), "no filter after Undo: \(cutlist.label)")
    }

    /// "Effects" on the Sound page lists the app's own sounds; + puts one on the sound lane at the playhead, selected.
    func testAddingABuiltInSoundEffectPutsItAtThePlayhead() {
        waitForTimeline()
        app.goToEditorPage("sound")
        let tool = app.buttons["soundEffectsTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 5), "the Sound page offers sound effects: \(cutlist.label)")
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "soundEffectsTool").firstMatch.swipeLeft() }
        let playhead = state().playhead
        tool.tap()
        let add = app.buttons["sfxAdd-ding"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the sound effect sheet lists Ding")
        add.tap()
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && probe("aus").isEmpty { Thread.sleep(forTimeInterval: 0.2) }
        let sounds = probe("aus").split(separator: ",").map(String.init)
        XCTAssertEqual(sounds.count, 1, "one sound on the timeline: \(cutlist.label)")
        let start = Double(sounds.first?.split(separator: "+").first ?? "") ?? -1
        XCTAssertEqual(start, playhead, accuracy: 0.05, "it starts at the playhead: \(cutlist.label)")
        XCTAssertEqual(probe("sel"), "audio", "and it is selected: \(cutlist.label)")
        XCTAssertTrue(app.otherElements["lane-audio-0"].waitForExistence(timeout: 5) || app.descendants(matching: .any)["lane-audio-0"].exists, "the sound lane is shown")
    }

    /// A timelapse that fails (`-failtimelapse`, the first try only) shows the alert; "Send the log" opens the share sheet
    /// with the log, and "Try again" makes it (build 92 remembered the failure and only ever played the footage).
    func testAFailedTimelapseOffersTheLogAndTryAgainMakesIt() {
        app.terminate()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro", "-failtimelapse"]
        app.launch()
        waitForTimeline()
        let clip = app.buttons["Clip"]
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) { cutPoint().tap() }
        XCTAssertTrue(clip.exists, "the cut is selected: \(cutlist.label)")
        let tool = app.buttons["timelapseTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 5), "the clip row offers Timelapse")
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "timelapseTool").firstMatch.swipeLeft() }
        tool.tap()
        XCTAssertTrue(app.buttons["tlInterval-1"].waitForExistence(timeout: 10), "the timelapse panel opened")
        app.buttons["tlInterval-1"].tap()
        app.buttons["tlRate-30"].tap()
        app.buttons["tlApply"].tap()
        let alert = app.alerts["The timelapse couldn't be made"]
        XCTAssertTrue(alert.waitForExistence(timeout: 30), "the failure is shown: \(cutlist.label)")
        // the log first: the share sheet opens with it
        alert.buttons["Send the log"].tap()
        let share = app.otherElements["ActivityListView"]
        let shareShown = share.waitForExistence(timeout: 15) || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 5)
        XCTAssertTrue(shareShown, "the share sheet opened with the log")
        for close in [app.buttons["Close"], app.buttons["닫기"]] where close.exists && close.isHittable {
            close.tap()
            break
        }
        let gone = NSPredicate(format: "exists == false")
        if XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: share)], timeout: 3) != .completed, share.exists {
            share.swipeDown(velocity: .fast)
        }
        XCTAssertNotEqual(probe("tlready"), "Y", "the failed timelapse is not made yet: \(cutlist.label)")
        // applying again is "try again": the panel's Apply with the same settings makes it this time (the cut is
        // selected again first: the alert and the share sheet can leave it unselected)
        for _ in 0..<4 where !tool.waitForExistence(timeout: 2) { cutPoint().tap() }
        XCTAssertTrue(tool.exists, "the cut is selected again: \(cutlist.label)")
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "timelapseTool").firstMatch.swipeLeft() }
        tool.tap()
        XCTAssertTrue(app.buttons["tlApply"].waitForExistence(timeout: 10), "the timelapse panel opened again")
        app.buttons["tlApply"].tap()
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline && probe("tlready") != "Y" && !alert.exists { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertFalse(alert.exists, "no second failure: \(cutlist.label)")
        XCTAssertEqual(probe("tlready"), "Y", "applying again made the timelapse: \(cutlist.label)")
    }

    /// "1.000-2.000,3.000-4.000" or "1.000+2.000,..." as pairs
    func pairs(_ key: String) -> [(Double, Double)] {
        probe(key).split(separator: ",").compactMap { item in
            let sep: Character = item.contains("+") ? "+" : "-"
            let v = item.split(separator: sep).compactMap { Double($0) }
            return v.count == 2 ? (v[0], v[1]) : nil
        }
    }

    /// A subtitle and an overlay inside the cut: the timelapse shrinks the subtitle and moves the overlay's start with its
    /// scene (length kept); "Remove timelapse" in the sheet puts both back.
    func testTimelapseMovesLayersAndRemoveRestoresThem() {
        app.terminate()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro", "-layers=sub,pip"]
        app.launch()
        waitForTimeline()
        let layersIn = Date().addingTimeInterval(60)
        while Date() < layersIn && (pairs("subs").isEmpty || pairs("ovs").isEmpty) { Thread.sleep(forTimeInterval: 0.5) }
        let subs0 = pairs("subs"), ovs0 = pairs("ovs"), cut = state().cuts.first ?? (0, 0, false)
        XCTAssertEqual(subs0.count, 1, "the demo subtitle is there: \(cutlist.label)")
        XCTAssertEqual(ovs0.count, 1, "the demo overlay is there: \(cutlist.label)")
        guard let sub0 = subs0.first, let ov0 = ovs0.first else { return }
        XCTAssertLessThan(sub0.1, cut.1, "the subtitle is inside the first cut: \(cutlist.label)")

        let clip = app.buttons["Clip"]
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) { cutPoint().tap() }
        XCTAssertTrue(clip.exists, "the cut is selected: \(cutlist.label)")
        let tool = app.buttons["timelapseTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 5))
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "timelapseTool").firstMatch.swipeLeft() }
        tool.tap()
        XCTAssertTrue(app.buttons["tlInterval-1"].waitForExistence(timeout: 10), "the timelapse panel opened")
        app.buttons["tlInterval-1"].tap()
        app.buttons["tlRate-30"].tap()
        app.buttons["tlApply"].tap()
        let applied = Date().addingTimeInterval(20)
        while Date() < applied && !probe("tl").hasPrefix("1/30") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(probe("tl").hasPrefix("1/30"), "the cut is a timelapse: \(cutlist.label)")
        // the cut starts at 0 on the timeline, so a time inside it becomes time / 30 (snapped to a frame)
        guard let sub1 = pairs("subs").first, let ov1 = pairs("ovs").first else { return XCTFail("layers gone: \(cutlist.label)") }
        XCTAssertEqual(sub1.0, sub0.0 / 30, accuracy: 0.05, "the subtitle start shrinks with the cut: \(cutlist.label)")
        XCTAssertEqual(sub1.1, sub0.1 / 30, accuracy: 0.05, "the subtitle end shrinks with the cut: \(cutlist.label)")
        XCTAssertEqual(ov1.0, ov0.0 / 30, accuracy: 0.05, "the overlay start follows its scene: \(cutlist.label)")
        XCTAssertEqual(ov1.1, ov0.1, accuracy: 0.001, "the overlay keeps its length: \(cutlist.label)")

        // the sheet again, on the same cut: Remove timelapse
        for _ in 0..<4 where !clip.waitForExistence(timeout: 2) { cutPoint().tap() }
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "timelapseTool").firstMatch.swipeLeft() }
        tool.tap()
        let remove = app.buttons["tlRemove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "a timelapse cut offers Remove: \(cutlist.label)")
        remove.tap()
        let removed = Date().addingTimeInterval(10)
        while Date() < removed && probe("tl").contains("/") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertFalse(probe("tl").contains("/"), "no timelapse after Remove: \(cutlist.label)")
        guard let sub2 = pairs("subs").first, let ov2 = pairs("ovs").first else { return XCTFail("layers gone: \(cutlist.label)") }
        XCTAssertEqual(sub2.0, sub0.0, accuracy: 0.05, "the subtitle is back: \(cutlist.label)")
        XCTAssertEqual(sub2.1, sub0.1, accuracy: 0.05, "the subtitle is back: \(cutlist.label)")
        XCTAssertEqual(ov2.0, ov0.0, accuracy: 0.05, "the overlay is back: \(cutlist.label)")
        XCTAssertEqual(ov2.1, ov0.1, accuracy: 0.001, "the overlay length never changed: \(cutlist.label)")
    }

    func testStartIsTheEditorAndPlusOpensTheAlbumPicker() {
        app.terminate()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"]          // no -open: the app starts in the empty editor
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["addFirstVideos"].firstMatch.waitForExistence(timeout: 60), "the start screen is the editor, with a + in the preview")
        XCTAssertFalse(app.buttons["Cancel"].firstMatch.isHittable, "nothing to cancel in an empty editor")
        // projects and settings open from the More menu
        app.buttons["More"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 10))
        app.buttons["closeSettings"].tap()
        app.buttons["More"].tap()
        app.buttons["Projects"].tap()
        XCTAssertTrue(app.buttons["closeProjects"].waitForExistence(timeout: 10))
        app.buttons["closeProjects"].tap()
        // the + opens the album; one tap picks a video, the bar's button adds it
        app.descendants(matching: .any)["addFirstVideos"].firstMatch.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 60), "the + opens the album")
        cells.firstMatch.tap()
        XCTAssertTrue(app.buttons["mergeVideos"].waitForExistence(timeout: 10))
        app.buttons["mergeVideos"].tap()
        waitForTimeline()
        // closing (the X) keeps the edit in Projects and returns to the empty editor
        app.buttons["Close"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["addFirstVideos"].firstMatch.waitForExistence(timeout: 20), "a new edit starts in the empty editor")
    }

    func testThePickerKeepsSelectOnAndMergesTwoVideos() throws {
        app.terminate()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["addFirstVideos"].firstMatch.waitForExistence(timeout: 60))
        app.descendants(matching: .any)["addFirstVideos"].firstMatch.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 60))
        // the picker can only be tested against a library with two videos; a fresh simulator may hold one
        try XCTSkipIf(cells.count < 2, "this simulator's library has \(cells.count) video(s)")
        cells.firstMatch.tap()
        cells.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add 2'")).firstMatch.waitForExistence(timeout: 10), "two taps pick two videos")
        XCTAssertTrue(app.buttons["mergeVideos"].exists, "picking does not open the editor yet: the picker is still up")
    }

    func testGroupingShowsOneTabPerGroup() {
        app.terminate()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["addFirstVideos"].firstMatch.waitForExistence(timeout: 60))
        app.descendants(matching: .any)["addFirstVideos"].firstMatch.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["groupTab"].exists, "no tabs without grouping")
        app.buttons["groupMenu"].tap()
        app.buttons["By date"].tap()
        XCTAssertTrue(app.buttons["groupTab"].firstMatch.waitForExistence(timeout: 90), "grouping adds a tab per date (a large library takes a while to group)")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10), "the selected tab lists its videos")
    }

    func testSplittingOneVideoOffersADissolveAtTheSplit() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))        // playhead inside the clip
        XCTAssertFalse(app.buttons["dissolveSpot"].exists, "one unsplit clip has no boundary")
        splitAtPlayhead()
        let spot = app.buttons["dissolveSpot"].firstMatch
        XCTAssertTrue(spot.waitForExistence(timeout: 10), "a split makes a boundary that can dissolve")
        spot.tap()
        XCTAssertTrue(app.buttons["applyDissolve"].waitForExistence(timeout: 10))
        app.buttons["applyDissolve"].tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !cutlist.label.contains("dissolves=0.5") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(cutlist.label.contains("dissolves=0.5"), "the dissolve is on the split")
    }

    /// "Apply to all cuts" in the transition sheet sets a fade at every boundary, and the selected cut's yellow box still
    /// shows its right edge afterwards (the next cut starts early under a transition and used to cover it).
    func testApplyToAllCutsSetsEveryBoundary() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.55))
        splitAtPlayhead()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.55))
        splitAtPlayhead()
        let deadline0 = Date().addingTimeInterval(20)
        while Date() < deadline0 && state().cuts.count < 3 { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(state().cuts.count, 3, "two splits make three cuts: \(cutlist.label)")
        let spot = app.buttons["dissolveSpot"].firstMatch
        XCTAssertTrue(spot.waitForExistence(timeout: 10), "a boundary offers a transition")
        spot.tap()
        XCTAssertTrue(app.buttons["applyDissolve"].waitForExistence(timeout: 10))
        app.buttons["transition-fadeBlack"].tap()
        let everywhere = app.descendants(matching: .any)["transitionEverywhere"].firstMatch
        XCTAssertTrue(everywhere.waitForExistence(timeout: 5), "the sheet has the apply-to-all switch")
        everywhere.tap()
        XCTAssertEqual(everywhere.value as? String, "1", "the switch turned on")
        app.buttons["applyDissolve"].tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !cutlist.label.contains("dissolves=0.5,0.5") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(cutlist.label.contains("dissolves=0.5,0.5"), "every boundary got the fade: \(cutlist.label)")
    }

    func testDissolveCanBeAddedAtTheBoundaryBetweenTwoVideos() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))        // playhead inside the clip
        XCTAssertFalse(app.buttons["dissolveSpot"].exists, "one continuous clip has no boundary to dissolve on")
        openAddVideosAtThePlayhead()
        addOneVideo()
        let deadline0 = Date().addingTimeInterval(40)
        while Date() < deadline0 && state().cuts.count < 3 { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(state().cuts.count, 3, "the inserted video splits the cut under the playhead")
        point(width * 0.5).tap()                                                                // the dissolve row shows for a selected cut
        let spot = app.buttons["dissolveSpot"].firstMatch
        XCTAssertTrue(spot.waitForExistence(timeout: 10), "the boundary with the inserted video offers a dissolve")
        spot.tap()
        XCTAssertTrue(app.buttons["applyDissolve"].waitForExistence(timeout: 10))
        app.buttons["applyDissolve"].tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !cutlist.label.contains("dissolves=0.5") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(cutlist.label.contains("dissolves=0.5"), "the default 0.5 s dissolve is on the cut")
    }

    func testDraggingUpOnTheSpeedLaneSpeedsTheCutUp() {
        waitForTimeline()
        cutPoint().tap()                         // the speed row is only shown for a selected cut
        let lane = app.descendants(matching: .any)["speedLane"].firstMatch
        XCTAssertTrue(lane.waitForExistence(timeout: 10))
        let before = state().total
        let from = lane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -40)))        // two steps up: 1× -> 2×
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && state().total >= before - 0.01 { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertEqual(state().total, before / 2, accuracy: before * 0.05, "the cut plays at 2×, so the timeline is half as long")
    }

    /// Media → Videos: the way to put videos in at the playhead (the + at the end of the film adds after the last cut).
    private func openAddVideosAtThePlayhead() {
        let media = app.buttons["mediaTool"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 10), "the main row has Media")
        media.tap()
        let videos = app.buttons["mediaAddVideos"].firstMatch
        XCTAssertTrue(videos.waitForExistence(timeout: 5), "Media shows its row")
        videos.tap()
    }

    /// The + at the end of the film puts the videos after the last cut, wherever the playhead is (owner, 2026-11-29: a
    /// beginner taps the + behind the film to add "more", and the playhead in the middle used to split the cut there).
    func testPlusAtTheEndAddsAfterTheLastCutNotAtThePlayhead() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45), withVelocity: .slow, thenHoldForDuration: 0.2)
        let before = state()
        XCTAssertEqual(before.cuts.count, 1)
        XCTAssertGreaterThan(before.playhead, 0, cutlist.label)
        XCTAssertLessThan(before.playhead, before.total, cutlist.label)
        app.buttons["addVideosTile"].firstMatch.tap()
        addOneVideo()
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline && state().cuts.count < 2 { Thread.sleep(forTimeInterval: 0.5) }
        let after = state()
        XCTAssertEqual(after.cuts.count, 2, "one cut after the first, nothing split: \(cutlist.label)")
        XCTAssertEqual(after.cuts[0].0, before.cuts[0].0, accuracy: 1e-6, "the first cut is untouched: \(cutlist.label)")
        XCTAssertEqual(after.cuts[0].1, before.cuts[0].1, accuracy: 1e-6, "the first cut is untouched: \(cutlist.label)")
        XCTAssertEqual(after.playhead, before.total, accuracy: 0.1, "the playhead goes to the added video: \(cutlist.label)")
    }

    func testPlusTileAtTheEndOfTheClipStripAddsVideos() {
        waitForTimeline()
        let plus = app.buttons["addVideosTile"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "a visible + tile, not only the More menu")
        plus.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "the + tile opens the album")
        app.buttons["closePicker"].tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
    }

    /// Not an assertion test: selects five videos so their previews run together, for a system-log capture of the device.
    func testPreviewFiveVideosAtOnceForProfiling() throws {
        app.terminate()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-skimlog"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["addFirstVideos"].firstMatch.waitForExistence(timeout: 60))
        app.descendants(matching: .any)["addFirstVideos"].firstMatch.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 60))
        if CommandLine.arguments.contains("4K") || true { app.buttons["4K"].firstMatch.tap(); Thread.sleep(forTimeInterval: 3) }   // the heavy clips
        // cells 5...12 of the 4K list: past the short clips, so the 10 s hops happen; eight previews at once.
        // A library with fewer than six videos (a fresh simulator) has nothing to profile: skip instead of crashing on 5..<n.
        try XCTSkipIf(cells.count < 6, "the profiling run needs a library of at least six videos")
        for i in 5..<min(13, cells.count) { cells.element(boundBy: i).tap(); Thread.sleep(forTimeInterval: 0.4) }
        Thread.sleep(forTimeInterval: 50)
    }

    func testPinchZoomsTheTimeline() {
        waitForTimeline()
        let before = state().pps
        timeline.pinch(withScale: 2.0, velocity: 1.5)
        XCTAssertGreaterThan(state().pps, before * 1.3, "pinch out should zoom in")
        timeline.pinch(withScale: 0.4, velocity: -1.5)
        XCTAssertLessThan(state().pps, before * 1.3 * 2, "pinch in should zoom back out")
    }

    // MARK: menu flows

    func testInsertAnotherVideoAtThePlayhead() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45), withVelocity: .slow, thenHoldForDuration: 0.2)
        let before = state()
        XCTAssertEqual(before.cuts.count, 1)
        XCTAssertGreaterThan(before.playhead, 0, cutlist.label)
        XCTAssertLessThan(before.playhead, before.total, cutlist.label)

        openAddVideosAtThePlayhead()                                                             // Media → Videos inserts at the playhead
        // any other video of the library (the one being edited is dimmed and ignored); the first enabled cell is fine
        addOneVideo()

        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline && state().cuts.count < 3 { Thread.sleep(forTimeInterval: 0.5) }
        let after = state()
        XCTAssertEqual(after.cuts.count, 3, "the cut under the playhead should split around the new video: \(cutlist.label)")
        XCTAssertEqual(after.cuts[0].1, after.cuts[2].0, accuracy: 1e-6, "the two halves of the original meet at the split point")
        XCTAssertTrue(app.descendants(matching: .any)["clipStrip"].waitForExistence(timeout: 5), "added videos appear as album-style tiles")
        // album-style paging: swipe the preview to the next video, then back; the timeline follows the playhead
        let preview = app.descendants(matching: .any)["preview"].firstMatch
        func pagePreview(right: Bool) {
            XCTAssertTrue(preview.waitForExistence(timeout: 15))
            let start = preview.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.2 : 0.8, dy: 0.5))
            let end = preview.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.8 : 0.2, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
            XCTAssertEqual(probe("sel"), "none", "paging must not arm picture adjustment: \(cutlist.label)")
        }
        let inserted = state()                                        // the playhead sits on the inserted video
        XCTAssertEqual(inserted.clip, 1)
        pagePreview(right: true)
        XCTAssertEqual(state().clip, 0, "swiping right shows the previous video")
        XCTAssertEqual(state().playhead, 0, accuracy: 0.01, "and its timeline position")
        pagePreview(right: false)
        XCTAssertEqual(state().clip, 1, "swiping left shows the next video")
        XCTAssertEqual(state().playhead, inserted.playhead, accuracy: 0.05)
        // Remove hides just the inserted scene. Preserve both original halves and the recoverable cut.
        let order = probe("order")
        app.buttons["removeClip2"].tap()
        XCTAssertTrue(app.buttons["removeClip2"].waitForNonExistence(timeout: 10))
        XCTAssertEqual(state().cuts.map { $0.2 }, [false, true, false], cutlist.label)
        XCTAssertEqual(probe("order"), order)
        XCTAssertTrue(app.buttons["removedScenes"].waitForExistence(timeout: 10))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["removeClip2"].waitForExistence(timeout: 10))
        XCTAssertEqual(state().cuts.map { $0.2 }, [false, false, false], cutlist.label)
        XCTAssertEqual(probe("order"), order)
        // a tile moves with the finger at once, no press and hold: the second video dragged onto the first comes first
        let inOrder = state()
        let tile = { (n: Int) in self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Video \(n),")).firstMatch }
        tile(2).press(forDuration: 0.05, thenDragTo: tile(1))
        let reordered = state()
        XCTAssertEqual(reordered.cuts.count, 3)
        XCTAssertEqual(reordered.cuts[0].1 - reordered.cuts[0].0, inOrder.cuts[1].1 - inOrder.cuts[1].0, accuracy: 1e-6, "the inserted video now leads the timeline")
        XCTAssertEqual(reordered.cuts[2].1, inOrder.cuts[2].1, accuracy: 1e-6, "nothing was lost in the move")
        app.buttons["Undo"].tap()
        XCTAssertEqual(state().cuts[0].1, inOrder.cuts[0].1, accuracy: 1e-6, "undo puts the videos back in their order")
        app.buttons["Undo"].tap()
        XCTAssertEqual(state().cuts.count, 1, "one more undo removes the insertion")
    }

    func testSaveCurrentFrameShowsConfirmation() {
        waitForTimeline()
        app.buttons["More"].tap()
        app.buttons["Save frame as photo"].tap()
        // the toast shows for 2.2 s and can be gone by the time the menu has closed and the query runs (8 of 8 misses on a
        // quiet Mac, while the frame was saved each time): the probe keeps what was said
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !cutlist.label.contains("said=Frame saved to your library") { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(cutlist.label.contains("said=Frame saved to your library"), cutlist.label)
    }

    /// Zoomed in far enough, the ruler shows one line per frame (frames at least 8 pt apart), and the + sits right
    /// after the last cut once the end of the film is on screen. The screenshot is kept for a look by eye.
    func testZoomedInRulerShowsFrameLines() {
        waitForTimeline()
        for _ in 0..<6 where state().pps < 300 { timeline.pinch(withScale: 3.0, velocity: 3) }
        XCTAssertGreaterThan(state().pps, 240, "zoomed in to more than 8 pt per frame at 30 fps")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "frame-lines"; shot.lifetime = .keepAlways; add(shot)
        // drag the film end into view: the + follows the last cut, and there is still only one +
        let s = state()
        point(width / 2).press(forDuration: 0.05, thenDragTo: point(width / 2 - min((s.total - s.playhead) * s.pps, width * 0.45)))
        timeline.pinch(withScale: 0.2, velocity: -3)
        let end = XCTAttachment(screenshot: app.screenshot()); end.name = "end-plus"; end.lifetime = .keepAlways; add(end)
        XCTAssertEqual(app.buttons.matching(identifier: "addVideosTile").count, 1, "one + at a time")
    }

    /// VLLO-style main row: Media opens its own row (videos, photo, image file, empty space) with a way back.
    func testMediaOpensItsOwnRow() {
        waitForTimeline()
        let media = app.buttons["mediaTool"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 10), "the main row has Media")
        media.tap()
        XCTAssertTrue(app.buttons["mediaAddVideos"].firstMatch.waitForExistence(timeout: 5), "Media shows its row")
        XCTAssertFalse(app.buttons["mediaTool"].firstMatch.exists, "the main row is gone meanwhile")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["mediaTool"].firstMatch.waitForExistence(timeout: 5), "back to the main row")
    }
}

extension XCTestCase {
    /// What the touch handlers saw, as name -> seconds on the app's clock (the first of each name).
    func touchTimes(in label: String) -> [String: Double] {
        var times: [String: Double] = [:]
        for part in label.split(separator: ";") where part.hasPrefix("touches=") {
            for entry in part.dropFirst("touches=".count).split(separator: " ") {
                let pair = entry.split(separator: "@")
                guard pair.count == 2, let name = pair[0].first.map(String.init), let at = Double(pair[1]), times[name] == nil else { continue }
                times[name] = at
            }
        }
        return times
    }
}
