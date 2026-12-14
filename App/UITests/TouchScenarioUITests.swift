import XCTest

/// The touches of the editor, walked through the way a person would use them rather than one handler at a time:
/// what a + slot does after it has been picked, and what a video tile does under a tap, a slip of the finger and a drag.
/// The single steps are in `SelectionBeforeAddUITests` and `TimelineGestureUITests`; these are the paths between them.
final class TouchScenarioUITests: XCTestCase {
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
    var cells: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "asset-cell") }
    var subtitleField: XCUIElement { app.descendants(matching: .any)["subtitleText"].firstMatch }
    var width: Double { Double(timeline.frame.width) }

    func field(_ name: String) -> String {
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == name { return kv[1] }
        }
        return "?"
    }

    func selection() -> String { field("sel") }
    var playhead: Double { Double(field("playhead")) ?? -1 }

    /// The videos in timeline order, each by the start of its id.
    func cutLengths() -> [String] { field("order").split(separator: ",").map(String.init) }

    func waitForSelection(_ kind: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && selection() != kind { Thread.sleep(forTimeInterval: 0.2) }
        return selection() == kind
    }

    func waitForTimeline() {
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        XCTAssertTrue(cutlist.waitForExistence(timeout: 10))
    }

    func point(_ x: Double) -> XCUICoordinate {
        timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: timeline.frame.height / 2))
    }

    func pill(_ lane: String) -> XCUIElement { app.buttons["emptySegment-\(lane)"].firstMatch }
    func tile(_ n: Int) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Video \(n),")).firstMatch }

    func touchTimes() -> [String: Double] {
        var times: [String: Double] = [:]
        for part in cutlist.label.split(separator: ";") where part.hasPrefix("touches=") {
            for entry in part.dropFirst("touches=".count).split(separator: " ") {
                let pair = entry.split(separator: "@")
                guard pair.count == 2, let name = pair[0].first.map(String.init), let at = Double(pair[1]), times[name] == nil else { continue }
                times[name] = at
            }
        }
        return times
    }

    func closePicker() {
        let close = app.buttons["closePicker"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
    }

    /// Adds up to `count` more videos from the album; returns how many videos the edit holds afterwards.
    func addVideos(_ count: Int) -> Int {
        let before = cutLengths().count
        app.buttons["addVideosTile"].firstMatch.tap()
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 30), "the album opens")
        let merge = app.buttons["mergeVideos"]
        // the add button reads "Add 3 …": that number is how many are picked (a dimmed cell, or a second tap, does not add one)
        func chosen() -> Int { Int(merge.label.split(separator: " ").dropFirst().first ?? "") ?? (merge.isEnabled ? 1 : 0) }
        var picked = 0
        for i in 0..<min(cells.count, count + 10) where picked < count {
            cells.element(boundBy: i).tap()
            Thread.sleep(forTimeInterval: 0.6)
            if chosen() < picked { cells.element(boundBy: i).tap(); Thread.sleep(forTimeInterval: 0.6) }   // that tap took one away: put it back
            picked = max(picked, chosen())
        }
        XCTAssertGreaterThan(picked, 0, "no video could be picked")
        merge.tap()
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline && cutLengths().count < before + picked { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(Set(cutLengths()).count, cutLengths().count, "every video is a different one")
        Thread.sleep(forTimeInterval: 1.5)
        var tiles = 0
        while tile(tiles + 1).exists { tiles += 1 }
        return tiles
    }

    // MARK: the + slots

    /// "One tap only picks it, and I can still move left and right": the slot is picked, the film is dragged with the
    /// finger starting on the slot, and nothing has opened. The next tap on the slot opens the album.
    func testAPickedSlotStillLetsTheTimelineMoveAndOpensOnTheNextTap() {
        waitForTimeline()
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.6))          // off the very start, room both ways
        let slot = pill("audio")
        XCTAssertTrue(slot.waitForExistence(timeout: 10))
        slot.tap()
        XCTAssertTrue(waitForSelection("empty"), "the first tap picks the slot (sel=\(selection()))")

        let from = playhead
        let start = slot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0.2)
        XCTAssertGreaterThan(playhead, from + 0.2, "a drag that starts on the picked slot moves the film (\(from) -> \(playhead))")
        let times = touchTimes()
        if let down = times["D"], let scrub = times["S"] {
            XCTAssertLessThan(scrub - down, 0.25, "and it moves without waiting (\(scrub - down) s)")
        } else { XCTFail("the drag was not logged: \(times)") }
        XCTAssertFalse(cells.firstMatch.waitForExistence(timeout: 2), "moving the film opens nothing")
        XCTAssertEqual(selection(), "empty", "the slot is still the picked one after the move")

        let back = playhead
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 80, dy: 0)))
        XCTAssertLessThan(playhead, back - 0.1, "and the other way (\(back) -> \(playhead))")

        pill("audio").tap()
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "the next tap on the picked slot opens the album (sel=\(selection()))")
        closePicker()
    }

    /// Going from one lane's slot to the other's only moves the pick; each slot opens on its own second tap.
    func testTappingTheOtherLanesSlotMovesThePickWithoutOpening() {
        waitForTimeline()
        XCTAssertTrue(pill("audio").waitForExistence(timeout: 10))
        pill("audio").tap()
        XCTAssertTrue(waitForSelection("empty"))
        pill("subtitle").tap()
        XCTAssertFalse(subtitleField.waitForExistence(timeout: 2), "the subtitle slot's first tap opens nothing, though a slot was already picked")
        XCTAssertFalse(cells.firstMatch.exists, "and the album did not open either")
        XCTAssertEqual(selection(), "empty")
        pill("audio").tap()
        XCTAssertFalse(cells.firstMatch.waitForExistence(timeout: 2), "back on the music slot: picked again, not opened")
        pill("audio").tap()
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "its own second tap opens the album: \(cutlist.label)")
        closePicker()
    }

    /// Duplicate puts a copy of the picked cut right after it: the film is twice as long, the copy is picked and the
    /// playhead waits at its start; Undo takes the copy away again.
    func testDuplicateCopiesThePickedCutAndUndoRemovesIt() {
        waitForTimeline()
        let before = Double(field("total")) ?? 0
        XCTAssertGreaterThan(before, 1, cutlist.label)
        point(width * 0.7).tap()
        XCTAssertTrue(waitForSelection("cut"), "the film is picked: \(cutlist.label)")
        let duplicate = app.buttons["duplicateTool"].firstMatch
        XCTAssertTrue(duplicate.waitForExistence(timeout: 10), "Duplicate is in the cut's tool row")
        duplicate.tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (Double(field("total")) ?? 0) < before * 1.9 { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(Double(field("total")) ?? 0, before * 2, accuracy: 0.1, "the copy doubles the film: \(cutlist.label)")
        XCTAssertEqual(playhead, before, accuracy: 0.1, "the playhead is at the copy's start: \(cutlist.label)")
        XCTAssertEqual(selection(), "cut", "the copy is picked: \(cutlist.label)")
        app.buttons["Undo"].firstMatch.tap()
        let back = Date().addingTimeInterval(10)
        while Date() < back, (Double(field("total")) ?? 0) > before * 1.1 { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(Double(field("total")) ?? 0, before, accuracy: 0.1, "Undo takes the copy away: \(cutlist.label)")
    }

    /// The ⋯ menu renames the project: the typed name replaces the old one.
    func testRenamingTheProjectFromTheMenuKeepsTheTypedName() {
        waitForTimeline()
        app.buttons["More"].firstMatch.tap()
        let item = app.buttons["Rename project…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "the menu has Rename project…")
        item.tap()
        let nameField = app.alerts.textFields.firstMatch   // an alert's field does not carry its identifier
        XCTAssertTrue(nameField.waitForExistence(timeout: 10), "the name field is up")
        let old = (nameField.value as? String) ?? ""
        nameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2) + "Beach day")
        let typed = (nameField.value as? String) ?? "?"
        let save = app.alerts.buttons["Save"].firstMatch
        XCTAssertTrue(save.exists, "the alert has Save")
        // the first tap on the alert's button is sometimes swallowed while the keyboard settles: tap until the alert is gone
        var taps = 0
        while app.alerts.count > 0, taps < 4 {
            save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            taps += 1
            Thread.sleep(forTimeInterval: 1.5)
        }
        let stillUp = "\(app.alerts.count) after \(taps) taps"
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, field("name") != "Beach day" { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(field("name"), "Beach day", "the project carries the typed name (field showed '\(typed)', was '\(old)', alerts after Save: \(stillUp)): \(cutlist.label)")
    }

    /// A slot that was picked and then left (a cut was tapped instead) starts over: its next tap picks, not opens.
    func testASlotLeftForACutStartsOver() {
        waitForTimeline()
        XCTAssertTrue(pill("subtitle").waitForExistence(timeout: 10))
        pill("subtitle").tap()
        XCTAssertTrue(waitForSelection("empty"), "the first tap picks the slot: \(cutlist.label)")
        point(width * 0.7).tap()
        XCTAssertTrue(waitForSelection("cut"), "tapping the film picks the cut and lets go of the slot (sel=\(selection()))")
        pill("subtitle").tap()
        XCTAssertTrue(waitForSelection("empty"), "the slot is picked again (sel=\(selection()))")
        XCTAssertFalse(subtitleField.waitForExistence(timeout: 2), "and nothing opened: the earlier tap does not count")
        pill("subtitle").tap()
        XCTAssertTrue(subtitleField.waitForExistence(timeout: 10), "the second tap in a row opens the text sheet")
    }

    /// A placed subtitle: one tap picks it and opens nothing; a slot elsewhere is not opened by the tap that leaves it.
    func testAPlacedSubtitleIsPickedByOneTapAndNotOpened() {
        waitForTimeline()
        app.buttons["Text"].firstMatch.tap()
        XCTAssertTrue(waitForSelection("subtitle"))
        point(width * 0.7).tap()                                                             // leave it for the cut
        XCTAssertTrue(waitForSelection("cut"), "sel=\(selection())")
        let piece = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'lane-subtitle'")).firstMatch
        XCTAssertTrue(piece.waitForExistence(timeout: 10), "the subtitle sits on its lane")
        // the lane runs the whole film; the subtitle was put at the playhead, which is the middle of the timeline
        timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: width / 2 + 6, dy: piece.frame.midY - timeline.frame.minY)).tap()
        XCTAssertTrue(waitForSelection("subtitle"), "one tap picks the subtitle: \(cutlist.label)")
        XCTAssertFalse(subtitleField.waitForExistence(timeout: 2), "and does not open it")
        pill("audio").tap()
        XCTAssertTrue(waitForSelection("empty"), "the music slot takes the pick from the subtitle: \(cutlist.label)")
        XCTAssertFalse(cells.firstMatch.waitForExistence(timeout: 2), "without opening")
    }

    // MARK: the video tiles

    /// Three videos, all on screen: a tap jumps, a slip of the finger changes nothing, a drag moves the tile either way.
    func testTilesThatFitFollowATapASlipAndADrag() throws {
        waitForTimeline()
        let count = addVideos(2)
        try XCTSkipIf(count < 3, "the album gave \(count) video(s)")
        let order = cutLengths()

        tile(1).tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(field("clip"), "0", "a tap on the first tile goes to the first video")
        tile(3).tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(field("clip"), "2", "a tap on the third tile goes to the third video")
        XCTAssertEqual(cutLengths(), order, "taps move nothing")

        let middle = tile(2).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 14, dy: 0)))
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(cutLengths(), order, "a slip of the finger (14 points) leaves the tile where it was")
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -60)))
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(cutLengths(), order, "a drag straight up moves nothing")
        tile(1).tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(field("clip"), "0", "and the tiles still answer a tap afterwards")

        tile(1).press(forDuration: 0.05, thenDragTo: tile(3))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(cutLengths(), [order[1], order[2], order[0]], "the first tile dragged onto the last goes last, at once")
        tile(3).press(forDuration: 0.05, thenDragTo: tile(2))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(cutLengths(), [order[1], order[0], order[2]], "the last dragged one place back lands in the middle")
        app.buttons["Undo"].tap(); app.buttons["Undo"].tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(cutLengths(), order, "two undos put the videos back")
    }

    /// More tiles than the screen holds: a tile still moves at once, either way, and held at the edge of the screen it
    /// rides the strip along to videos that were out of sight.
    func testTilesThatDoNotFitMoveAtOnceAndScrollTheStripAtTheEdge() throws {
        waitForTimeline()
        // enough tiles to overflow this window width (5 on a phone; more on a wide iPad strip)
        let needed = max(5, Int(ceil(width / 90.0)))
        let count = addVideos(needed)
        try XCTSkipIf(count < 5, "the album gave \(count) video(s); the strip only overflows from five on this phone")
        let order = cutLengths()
        let strip = app.descendants(matching: .any)["clipStrip"].firstMatch

        tile(1).tap()                                                                            // the strip shows its start
        Thread.sleep(forTimeInterval: 1.0)
        try XCTSkipIf(tile(count).frame.maxX <= strip.frame.maxX,
                      "the album gave \(count) video(s), which all fit in this \(Int(strip.frame.width)) pt strip")
        XCTAssertLessThan(tile(count).frame.minX, strip.frame.maxX + 400)
        XCTAssertGreaterThan(tile(count).frame.maxX, strip.frame.maxX, "the last tile is out of sight: the strip overflows")

        tile(2).press(forDuration: 0.05, thenDragTo: tile(1))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(Array(cutLengths().prefix(3)), [order[1], order[0], order[2]], "the second tile dragged onto the first comes first, at once")
        app.buttons["Undo"].tap(); Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(cutLengths(), order)

        tile(1).press(forDuration: 0.05, thenDragTo: tile(2))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(Array(cutLengths().prefix(3)), [order[1], order[0], order[2]], "the first dragged onto the second changes places with it")
        app.buttons["Undo"].tap(); Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(cutLengths(), order)

        // held at the right edge, the first tile rides the strip to the end of the row
        tile(1).tap(); Thread.sleep(forTimeInterval: 1.0)
        let edge = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
        tile(1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: edge, withVelocity: .default, thenHoldForDuration: 3.0)
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(cutLengths().last, order[0], "the first video went to the end of the row, past tiles that were out of sight: \(cutLengths())")
        XCTAssertEqual(cutLengths().sorted(), order.sorted(), "nothing lost in the move")
        app.buttons["Undo"].tap(); Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(cutLengths(), order, "undo puts it back")
    }
}
