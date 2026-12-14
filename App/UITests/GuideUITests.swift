import XCTest

/// The guidance for a first-time editor (docs/UX-MODEL.md): the start screen instead of an empty editor, the hint bar that
/// follows the state of the edit, the reason a dimmed tool gives when tapped, the guide, and the three ways to save.
final class GuideUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(open: Bool) {
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"] + (open ? ["-open", "0"] : [])
        app.launch()
    }

    var timeline: XCUIElement { app.descendants(matching: .any)["timeline"].firstMatch }
    var hint: XCUIElement { app.buttons["editorHint"].firstMatch }

    func point(_ x: Double) -> XCUICoordinate {
        timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: timeline.frame.height / 2))
    }

    /// Waits until the hint bar names `state` (its accessibility value), and says what it showed instead.
    func waitForHint(_ states: [String], timeout: TimeInterval = 8, _ message: String) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = hint.value as? String, states.contains(value) { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("\(message): the hint is \"\(hint.value as? String ?? "nil")\" (\(hint.label))")
    }

    func testTheStartScreenSaysWhatToDoAndOpensTheGuide() {
        launch(open: false)
        XCTAssertTrue(app.descendants(matching: .any)["addFirstVideos"].firstMatch.waitForExistence(timeout: 60), "the start screen")
        XCTAssertTrue(app.buttons["trySamples"].exists, "practice with the samples")
        // none of the editor's dimmed rows: nothing to split, nothing to export, no hint about a timeline that is not there
        XCTAssertFalse(app.buttons["Split"].exists, "no tool row before there is a video")
        XCTAssertFalse(app.buttons["exportVideo"].exists, "no Export before there is a video")
        XCTAssertFalse(hint.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Step 1'")).firstMatch.exists, "the three steps are spoken")

        app.buttons["openHelp"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["helpList"].firstMatch.waitForExistence(timeout: 10), "the guide opens")
        let recipe = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Remove a part from the middle'")).firstMatch
        XCTAssertTrue(recipe.exists, "a recipe for the commonest job")
        recipe.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'tap Split'")).firstMatch.waitForExistence(timeout: 5), "its steps unfold")
        app.buttons["closeHelp"].tap()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 5))
    }

    func testTheHintFollowsTheEdit() {
        launch(open: true)
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        XCTAssertTrue(hint.waitForExistence(timeout: 10), "the hint bar is above the tools")
        waitForHint(["split"], "an untouched video asks for the first split")

        // the playhead goes inside the video, and Split makes two pieces: now the hint is about deleting one
        let width = Double(timeline.frame.width)
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.45))
        app.buttons["Split"].firstMatch.tap()
        waitForHint(["delete", "cut"], "after a split the hint is about deleting (the new piece may be selected)")

        // Delete hatches the piece under the white line; the hint says what hatched means (and how to get it back)
        app.buttons["Delete"].firstMatch.tap()
        waitForHint(["deleted", "save"], "after a delete the hint is about the hatched piece or about saving")

        // undo twice: back at the beginning
        app.buttons["Undo"].firstMatch.tap()
        app.buttons["Undo"].firstMatch.tap()
        waitForHint(["split"], "undo takes the hint back with the edit")

        // the hint bar is a button: it opens the guide
        hint.tap()
        XCTAssertTrue(app.descendants(matching: .any)["helpList"].firstMatch.waitForExistence(timeout: 10), "a tap on the hint opens the guide")
        app.buttons["closeHelp"].tap()
    }

    func testADimmedToolSaysWhy() {
        launch(open: true)
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertFalse(undo.isEnabled, "nothing to undo in a new edit: the tool is dimmed")
        undo.tap()
        // The toast is gone 2.2 s after the tap. On a device the app never goes idle, so XCUITest's tap waits 60 s for
        // idle before it returns and the toast has already left (iPhone 11 Pro 0/4, 2026-12-05, while the app logged the
        // message each time). The `cutlist` probe keeps the last message (`said=`), which does not go away.
        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        let said = expectation(for: NSPredicate(format: "label CONTAINS ';said=Nothing to undo yet.;'"), evaluatedWith: cutlist)
        let result = XCTWaiter.wait(for: [said], timeout: 10)
        XCTAssertEqual(result, .completed, "a dimmed tool answers a tap: \(cutlist.label)")
    }

    func testExportOffersThreeWaysBeforeTheSettings() {
        launch(open: true)
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        app.buttons["exportVideo"].tap()
        let original = app.buttons["exportChoice-original"].firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 15), "the three ways to save come first")
        let tv = app.buttons["exportChoice-tv"].firstMatch
        XCTAssertTrue(tv.exists)
        XCTAssertTrue(app.buttons["exportChoice-small"].firstMatch.exists)

        // the TV choice is the MP4 setting, seen once the settings are unfolded (the sheet's list is lazy: scroll it, not the app)
        let list = app.collectionViews.containing(NSPredicate(format: "identifier IN %@",
            ["exportChoice-original", "exportChoice-tv", "exportChoice-small", "exportAdvanced", "outputContainer"])).firstMatch
        tv.tap()
        XCTAssertTrue(tv.isSelected, "the tapped way is the chosen one")
        let container = app.descendants(matching: .any)["outputContainer"].firstMatch
        if !container.exists {
            let more = app.buttons["exportAdvanced"].firstMatch
            for _ in 0..<6 where !more.isHittable { list.swipeUp() }
            more.tap()
        }
        // drag inside the form (not swipeUp, which starts near the sheet's bottom edge on iPad and can miss the scroll view)
        for _ in 0..<6 where !container.exists {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
        }
        XCTAssertTrue(container.waitForExistence(timeout: 5), "More settings unfolds the technical form")
        XCTAssertTrue(container.buttons["MP4"].isSelected, "the TV choice set MP4")

        // back to the default, so the next edit on this simulator starts from it
        for _ in 0..<6 where !original.isHittable { list.swipeDown() }
        original.tap()
        XCTAssertTrue(original.isSelected)
        app.buttons["Cancel"].firstMatch.tap()
    }

    /// The done screen offers to send the new video on: the share sheet opens with the saved video in it.
    func testTheDoneScreenOffersToShareTheNewVideo() {
        launch(open: true)
        XCTAssertTrue(timeline.waitForExistence(timeout: 60), "the editor never appeared")
        app.buttons["exportVideo"].tap()
        let start = app.buttons["startExport"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any)["exportWhere"].firstMatch.waitForExistence(timeout: 240), "the export finishes and says where the video went")
        let share = app.buttons["exportShare"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5), "a share button on the done screen")
        share.tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "the share sheet opens")
        // a swipe on the whole app closed the share sheet only now and then (1 of 3, 2026-11-28): use its own close
        // button when it has one, otherwise swipe the sheet itself, and try again once
        for _ in 0..<2 where !share.isHittable {
            let close = sheet.buttons.matching(NSPredicate(format: "label IN {'Close', '닫기'} OR identifier == 'Close'")).firstMatch
            if close.exists { close.tap() } else { sheet.swipeDown(velocity: .fast) }
            _ = share.waitForExistence(timeout: 5)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(share.waitForExistence(timeout: 10) && share.isHittable, "back on the done screen")
        app.buttons["OK"].firstMatch.tap()
    }
}
