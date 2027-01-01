import UIKit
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
        if app.state != .notRunning {
            app.terminate()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 20))
        }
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

    private func setCopyOnly(_ enabled: Bool) {
        let row = app.descendants(matching: .any)["copyOnly"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), editState)
        let target = enabled ? "1" : "0"
        if row.value as? String != target {
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10), editState)
            row.tap()
        }
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", target), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 10), .completed,
                       "Copy only should be \(target). \(row.debugDescription) \(editState)")
    }

    func testFirstEditThroughSavedVideo() throws {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        func step(_ number: Int, timeout: TimeInterval = 15) {
            let label = app.staticTexts["sampleStep-\(number)"].firstMatch
            let probe = app.descendants(matching: .any)["cutlist"].firstMatch
            XCTAssertTrue(label.waitForExistence(timeout: timeout), probe.exists ? probe.label : "lesson step \(number) missing")
        }
        step(1, timeout: 150)
        app.buttons["Split"].firstMatch.tap()
        step(2)
        app.buttons["Delete"].firstMatch.tap()
        step(3)
        app.buttons["removedScenes"].firstMatch.tap()
        let scene = app.buttons["reviewRemovedScene"].firstMatch
        XCTAssertTrue(scene.waitForExistence(timeout: 15))
        scene.tap()
        let middle = app.buttons["middleSelection"].firstMatch
        XCTAssertTrue(middle.waitForExistence(timeout: 15))
        let restore = app.buttons["restoreSelection"].firstMatch
        XCTAssertFalse(restore.isEnabled)
        middle.tap()
        XCTAssertTrue(restore.isEnabled)
        app.buttons["playRemovedSelection"].firstMatch.tap()
        restore.tap()
        step(4)
        XCTAssertTrue(app.buttons["removedScenes"].exists, "both excluded sides remain available")
        app.buttons["exportVideo"].tap()
        let export = app.buttons["startExport"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 25))
        XCTAssertTrue(app.descendants(matching: .any)["copyBlocked"].firstMatch.waitForExistence(timeout: 20))
        setCopyOnly(true)
        XCTAssertFalse(export.isEnabled, "strict copy must stop a cut inside a group of frames")
        setCopyOnly(false)
        XCTAssertTrue(export.isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
        step(4)
        app.buttons["exportVideo"].tap()
        XCTAssertTrue(export.waitForExistence(timeout: 25))
        export.tap()
        let watch = app.buttons["playSavedVideo"].firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 420), "saved output available for playback")
        watch.tap()
        let length = app.staticTexts["savedVideoLength"].firstMatch
        XCTAssertTrue(length.waitForExistence(timeout: 60))
        let seconds = try XCTUnwrap(length.label.split(separator: " ").compactMap { Double($0) }.first)
        // Each bundled movie contains 121 frames at 24 fps. The two discarded edges total 30 or 31 frames.
        XCTAssertEqual(seconds, 695.0 / 24, accuracy: 0.07, "saved duration must exclude both trimmed edges")
        app.buttons["closeSavedVideo"].tap()
        app.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(timeline.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["sampleStep-4"].exists)
    }

    func testCopyCheckFollowsOutputChoice() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["exportVideo"].tap()
        let ready = app.descendants(matching: .any)["copyReady"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 30))
        setCopyOnly(true)
        let export = app.buttons["startExport"].firstMatch
        XCTAssertTrue(export.isEnabled)
        let small = app.buttons["exportChoice-small"].firstMatch
        let form = app.collectionViews.containing(.any, identifier: "copyOnly").firstMatch
        if !small.exists || !small.isHittable { form.swipeUp() }
        XCTAssertTrue(small.wait(for: \.isHittable, toEqual: true, timeout: 10), editState)
        small.tap()
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: false, timeout: 10), editState)
        XCTAssertTrue(small.wait(for: \.isSelected, toEqual: true, timeout: 10), editState)
        let original = app.buttons["exportChoice-original"].firstMatch
        if !original.exists || !original.isHittable { app.collectionViews.firstMatch.swipeDown() }
        XCTAssertTrue(app.descendants(matching: .any)["copyBlocked"].firstMatch.waitForExistence(timeout: 10))
        original.tap()
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertTrue(ready.exists)
    }

    func testAssistantLinkOnlyOpensSettings() throws {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        let assistant = app.navigationBars["Editing assistant"].firstMatch
        for suffix in ["?preview=1", "/extra"] {
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            app.open(try XCTUnwrap(URL(string: "bokki-byoa-editor://connect" + suffix)))
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            XCTAssertFalse(assistant.waitForExistence(timeout: 2))
            XCTAssertTrue(sample.isHittable)
        }
        app.open(try XCTUnwrap(URL(string: "bokki-byoa-editor://connect")))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        XCTAssertTrue(assistant.waitForExistence(timeout: 20))
        let external = app.switches["Allow offering a preview to an agent"].firstMatch
        XCTAssertTrue(external.waitForExistence(timeout: 10))
        XCTAssertFalse(external.isEnabled)
        XCTAssertFalse(app.buttons["agentRestoreApprove"].exists)
    }

    func testDescribeRemovedRangeCancelAndApprove() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["Split"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-2"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-3"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["removedScenes"].firstMatch.tap()
        app.buttons["reviewRemovedScene"].firstMatch.tap()
        func propose() {
            let ask = app.buttons["agentRestoreRequest"].firstMatch
            XCTAssertTrue(ask.waitForExistence(timeout: 15))
            ask.tap()
            let input = app.alerts.textFields.firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 10))
            input.tap()
            input.typeText("middle half")
            let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'middle half'"), object: input)
            XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 10), .completed, editState)
            let preview = app.alerts.buttons["Preview"].firstMatch
            XCTAssertTrue(preview.wait(for: \.isHittable, toEqual: true, timeout: 10), editState)
            preview.tap()
            XCTAssertTrue(input.waitForNonExistence(timeout: 10), "range dialog still open. \(editState)")
            XCTAssertTrue(app.buttons["agentRestoreApprove"].waitForExistence(timeout: 10), editState)
            XCTAssertFalse(app.buttons["restoreScene"].exists)
        }
        propose()
        app.buttons["agentRestoreCancel"].tap()
        XCTAssertTrue(app.buttons["restoreScene"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["restoreSelection"].isEnabled)
        propose()
        app.buttons["agentRestoreApprove"].tap()
        XCTAssertTrue(app.staticTexts["sampleStep-4"].firstMatch.waitForExistence(timeout: 15))
    }

    private func captureSample(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDirectReviewNudgeAndBatchUndo() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["Split"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        let review = app.buttons["reviewTarget"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        review.tap()
        let next = app.buttons["startNextFrame"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        next.tap()
        captureSample("Review one frame")
        XCTAssertTrue(app.buttons["restoreSelection"].firstMatch.isEnabled)
        app.buttons["resetSelection"].firstMatch.tap()
        XCTAssertFalse(app.buttons["restoreSelection"].firstMatch.isEnabled)
        app.buttons["middleSelection"].firstMatch.tap()
        app.buttons["restoreSelection"].firstMatch.tap()
        let removed = app.buttons["removedScenes"].firstMatch
        XCTAssertTrue(removed.wait(for: \.label, toEqual: "Removed 2", timeout: 15))
        removed.tap()
        app.buttons["selectRemovedScenes"].firstMatch.tap()
        app.buttons["selectVisibleScenes"].firstMatch.tap()
        captureSample("Recover both sides")
        app.buttons["restoreCheckedScenes"].firstMatch.tap()
        XCTAssertTrue(removed.waitForNonExistence(timeout: 15))
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(removed.wait(for: \.label, toEqual: "Removed 2", timeout: 15))
    }

    func testTrimLeftReviewAndRestore() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["toolDirectory"].firstMatch.tap()
        let left = app.buttons["directory-removeLeft"].firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 15), editState)
        left.tap()
        let review = app.buttons["reviewTarget"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        review.tap()
        let whole = app.buttons["restoreScene"].firstMatch
        XCTAssertTrue(whole.waitForExistence(timeout: 15))
        whole.tap()
        XCTAssertTrue(app.buttons["removedScenes"].firstMatch.waitForNonExistence(timeout: 15))
    }

    private func switchPage(_ id: String) {
        let page = app.buttons["page-" + id].firstMatch
        if !page.waitForExistence(timeout: 2) {
            let current = ["cuts", "captions", "finish", "sound", "color"].map { app.buttons["page-" + $0].firstMatch }
                .first { $0.exists && $0.isSelected }
            guard let current else { return XCTFail("Missing active mode") }
            current.tap()
            // Some system action sheets expose only the localized action title.
            let names = ["cuts": "Cuts", "captions": "Captions", "finish": "Decor", "sound": "Sound", "color": "Color"]
            let action = app.buttons["mode-" + id].firstMatch
            if action.waitForExistence(timeout: 3) {
                action.tap()
            } else {
                let titledAction = app.sheets.buttons[names[id] ?? id].firstMatch
                XCTAssertTrue(titledAction.waitForExistence(timeout: 5))
                titledAction.tap()
            }
        }
        XCTAssertTrue(page.waitForExistence(timeout: 15), editState)
        if !page.isSelected { page.tap() }
        if !page.isSelected { captureSample("Unselected " + id) }
        XCTAssertTrue(page.wait(for: \.isSelected, toEqual: true, timeout: 10), editState)
        XCTAssertTrue(editState.contains(";page=" + id + ";"), editState)
    }

    private func selectFirstSource() {
        let source = app.buttons["sourceTile-0"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 15), editState)
        // A batch can scroll its first thumbnail entirely off the phone screen.
        guard source.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
            captureSample("First source unreachable")
            return XCTFail("First thumbnail must be tappable without scrolling: \(source.frame)")
        }
        source.tap()
    }

    // Unlike the library-based test, this also runs on a phone without Photos access.
    func testSampleTimelineSwipeResponse() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        XCTAssertTrue(timeline.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        let width = timeline.frame.width
        point(width * 0.8).press(forDuration: 0.05, thenDragTo: point(width * 0.3), withVelocity: .fast, thenHoldForDuration: 0.2)
        let state = editState
        let times = touchTimes(in: state)
        guard let down = times["D"], let scrub = times["S"] else { return XCTFail(state) }
        print("SAMPLE-SCRUB seconds", scrub - down)
        XCTAssertLessThan(scrub - down, 0.25, state)
        XCTAssertFalse(state.contains(";playhead=0.0000;"), state)
    }

    func testPageDialRotation() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        for (from, to, dy) in [("cuts", "captions", -47), ("captions", "finish", -47),
                               ("finish", "sound", -47), ("sound", "color", -47),
                               ("color", "cuts", -47), ("cuts", "color", 47)] {
            let active = app.buttons["page-" + from].firstMatch
            XCTAssertTrue(active.wait(for: \.isSelected, toEqual: true, timeout: 10))
            XCTAssertTrue(active.wait(for: \.isEnabled, toEqual: true, timeout: 30), editState)
            XCTAssertTrue(active.wait(for: \.isHittable, toEqual: true, timeout: 30), editState)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let frame = active.frame
            XCTAssertLessThanOrEqual(frame.maxX - app.frame.minX, 52, "Dial stays at the left edge")
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            let center = origin.withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY))
            center.press(forDuration: 0.12, thenDragTo: center.withOffset(CGVector(dx: 0, dy: CGFloat(dy))),
                      withVelocity: .slow, thenHoldForDuration: 0.12)
            captureSample("Dial release " + from + " to " + to)
            XCTAssertTrue(app.buttons["page-" + to].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 10), editState)
        }
    }

    func testCameraDialHomeInKorean() {
        app.launchArguments = ["-lang", "ko", "-ui-test", "-pro"]
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        let cuts = app.buttons["page-cuts"].firstMatch
        XCTAssertTrue(cuts.wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertEqual(cuts.label, "컷")
        XCTAssertEqual(cuts.frame.width, 48, accuracy: 1)
        XCTAssertEqual(cuts.frame.height, 44, accuracy: 1)
        captureSample("Camera dial lesson")
        app.buttons["skipLesson"].firstMatch.tap()
        XCTAssertTrue(app.buttons["toolDirectory"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let home = app.screenshot()
        let full = XCTAttachment(screenshot: home)
        full.name = "Camera dial home"
        full.lifetime = .keepAlways
        add(full)
        // Keep a native-pixel detail for checking the tiny dial markings.
        if let image = home.image.cgImage {
            let scale = CGFloat(image.width) / app.frame.width
            let region = CGRect(x: 0, y: (cuts.frame.midY - app.frame.minY - 57) * scale,
                                width: 140 * scale, height: 114 * scale)
            if let detail = image.cropping(to: region.integral) {
                let rim = XCTAttachment(image: UIImage(cgImage: detail), quality: .original)
                rim.name = "Camera dial detail"
                rim.lifetime = .keepAlways
                add(rim)
            }
        }
        // Start inside the exposed rim, not in the invisible part of the hit target.
        let start = cuts.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -24)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        let captions = app.buttons["page-captions"].firstMatch
        XCTAssertTrue(captions.wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertEqual(captions.label, "자막")
        captureSample("Camera dial captions")
    }

    func testDialKeepsPlayingUntilAnEditingToolIsOpened() throws {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        let play = app.buttons["playPause"].firstMatch
        let cuts = app.buttons["page-cuts"].firstMatch
        XCTAssertTrue(cuts.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let start = cuts.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        func field(_ prefix: String) throws -> String {
            String(try XCTUnwrap(editState.split(separator: ";").first { $0.hasPrefix(prefix) }))
        }
        let initialCuts = try field("cuts=")
        play.tap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -26)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        let ratio = app.buttons["pageRatio"].firstMatch
        XCTAssertTrue(ratio.wait(for: \.isHittable, toEqual: true, timeout: 5), editState)
        XCTAssertEqual(play.label, "Pause")
        XCTAssertFalse(app.buttons["sourceTile-0"].exists, "The hidden cut strip must leave the accessibility tree")
        let playhead = try field("playhead=")
        let advancing = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "NOT (label CONTAINS %@)", playhead + ";"), object: probe)
        XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 4), .completed, editState)
        XCTAssertEqual(play.label, "Pause")
        XCTAssertEqual(try field("cuts="), initialCuts)
        ratio.tap()
        let choice = app.buttons["ratio-fourFive"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        choice.tap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "Play", timeout: 10))
        XCTAssertEqual(try field("cuts="), initialCuts)
        switchPage("cuts")
        let clip = String(try field("clip=").dropFirst("clip=".count))
        let current = app.buttons["sourceTile-" + clip].firstMatch
        XCTAssertTrue(current.wait(for: \.isSelected, toEqual: true, timeout: 5), editState)
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5), editState)
    }

    func testShortDialTurnsAndHorizontalRejection() {
        startSampleEdit()
        let cuts = app.buttons["page-cuts"].firstMatch
        let captions = app.buttons["page-captions"].firstMatch
        XCTAssertTrue(cuts.wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertTrue(cuts.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let center = cuts.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // A sideways move towards the toolbar must not rotate or open the mode menu.
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 67, dy: -18)),
                     withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(cuts.isSelected)
        XCTAssertFalse(app.buttons["mode-captions"].exists)
        for (source, destination, dy) in [(cuts, captions, -24), (captions, cuts, 24),
                                          (cuts, captions, -15), (captions, cuts, 15)] {
            let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 4, dy: CGFloat(dy))),
                        withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(destination.wait(for: \.isSelected, toEqual: true, timeout: 5), editState)
            XCTAssertFalse(source.isSelected)
        }
    }

    func testDialEdgeDoesNotActivateToolsAndResetsScrolledRow() {
        startSampleEdit()
        switchPage("captions")
        let ratio = app.buttons["pageRatio"].firstMatch
        XCTAssertTrue(ratio.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let row = app.scrollViews.containing(.button, identifier: "pageRatio").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let tile = app.buttons["sourceTile-0"].firstMatch
        XCTAssertFalse(tile.exists && tile.isHittable)
        if !app.buttons["speechStudio"].firstMatch.isHittable {
            row.swipeLeft()
            XCTAssertTrue(ratio.wait(for: \.isHittable, toEqual: false, timeout: 5))
        }
        switchPage("cuts")
        XCTAssertTrue(app.buttons["Split"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let cuts = app.buttons["page-cuts"].firstMatch
        func snapshot() -> String? {
            let parts = editState.components(separatedBy: ";cuts=")
            return parts.count == 2 ? parts[1].components(separatedBy: ";").first : nil
        }
        let before = snapshot()
        XCTAssertNotNil(before)
        let edge = cuts.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.8))
        for distance in [56, 126] {
            edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: CGFloat(distance), dy: 2)),
                       withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(cuts.isSelected)
            XCTAssertFalse(app.buttons["mode-captions"].exists)
            XCTAssertEqual(before, snapshot())
        }
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 31, dy: -53)),
                   withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(ratio.wait(for: \.isHittable, toEqual: true, timeout: 10), editState)
        XCTAssertTrue(app.buttons["page-captions"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["ratio-fourFive"].exists)
        XCTAssertEqual(before, snapshot())
    }

    func testThreePageToolsAndCutLock() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        switchPage("cuts")
        captureSample("Cuts page")
        selectFirstSource()
        XCTAssertTrue(app.buttons["frameTool"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["videoWorkshop"].firstMatch.exists)
        switchPage("captions")
        XCTAssertTrue(app.buttons["pageRatio"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["pageRatio"].firstMatch.tap()
        let ratio = app.buttons["ratio-fourFive"].firstMatch
        XCTAssertTrue(ratio.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ratio-landscape"].exists)
        XCTAssertTrue(app.buttons["ratio-threeFour"].exists)
        ratio.tap()
        XCTAssertTrue(ratio.waitForNonExistence(timeout: 10))
        captureSample("Captions page 4x5")
        XCTAssertFalse(app.buttons["frameTool"].exists)
        XCTAssertFalse(app.buttons["mediaTool"].exists)
        let state = editState.components(separatedBy: ";").first
        timeline.tap()
        XCTAssertFalse(app.buttons["frameTool"].exists)
        switchPage("finish")
        XCTAssertTrue(app.buttons["stickersTool"].firstMatch.waitForExistence(timeout: 10))
        captureSample("Finish page")
        XCTAssertFalse(app.buttons["clipSound"].exists)
        switchPage("sound")
        XCTAssertTrue(app.buttons["clipSound"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["lookTool"].exists)
        captureSample("Sound page")
        switchPage("color")
        XCTAssertTrue(app.buttons["lookTool"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["clipSound"].exists)
        XCTAssertTrue(app.buttons["matchCamera"].firstMatch.exists)
        captureSample("Color page")
        XCTAssertFalse(app.buttons["pageRatio"].exists)
        XCTAssertFalse(app.buttons["mediaTool"].exists)
        XCTAssertEqual(editState.components(separatedBy: ";").first, state)
        switchPage("cuts")
        XCTAssertTrue(app.buttons["mediaTool"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["stickersTool"].exists)
    }

    func testSearchForReverseOpensVideoTools() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        selectFirstSource()
        app.buttons["toolDirectory"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertEqual(search.placeholderValue, "Search cut tools")
        search.tap()
        search.typeText("Reverse ")
        let workshop = app.buttons["directory-workshop"].firstMatch
        XCTAssertTrue(workshop.waitForExistence(timeout: 15))
        workshop.tap()
        XCTAssertTrue(app.buttons["applyVideoCopy"].firstMatch.waitForExistence(timeout: 20))
    }

    func testToolSearchOpensFilter() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        switchPage("color")
        app.buttons["toolDirectory"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertEqual(search.placeholderValue, "Search color tools")
        captureSample("Editing tools")
        search.tap()
        search.typeText("Filter")
        let filter = app.buttons["directory-look"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["directory-split"].exists)
        filter.tap()
        XCTAssertTrue(app.buttons["lookNone"].firstMatch.waitForExistence(timeout: 10))
    }

    private func startSampleEdit() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        selectFirstSource()
    }

    private func openDirectoryTool(_ id: String) {
        let directory = app.buttons["toolDirectory"].firstMatch
        XCTAssertTrue(directory.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        directory.tap()
        // A partially visible row can report hittable while the list is still decelerating.
        // Filter the directory to a single stable result before activating it.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15), editState)
        search.tap()
        let title = ["workshop": "Video tools", "matchCamera": "Match color", "detachSound": "Detach sound"]
        search.typeText(title[id] ?? id)
        let tool = app.buttons["directory-" + id].firstMatch
        XCTAssertTrue(tool.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        tool.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 15), "Tool directory did not close")
    }

    private func tapListAction(_ id: String) {
        let action = app.buttons[id].firstMatch
        // Do not scroll the new sheet past its first row during the presentation animation.
        if id == "makeProxy" || id == "removeProxy" || id == "matchReference" {
            XCTAssertTrue(action.waitForExistence(timeout: 20), editState)
        } else {
            for _ in 0..<5 {
                if action.waitForExistence(timeout: 2) && action.isHittable { break }
                app.swipeUp()
            }
        }
        guard action.wait(for: \.isHittable, toEqual: true, timeout: 20) else {
            captureSample("Unavailable " + id)
            return XCTFail("Cannot tap \(id): \(editState)")
        }
        action.tap()
    }

    private func waitForEdit(_ fragment: String, timeout: TimeInterval = 30) {
        let state = app.descendants(matching: .any)["cutlist"].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", fragment), object: state)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed, editState)
    }

    func testVideoProxyReverseAndUndo() {
        startSampleEdit()
        openDirectoryTool("workshop")
        tapListAction("makeProxy")
        XCTAssertTrue(app.navigationBars["Video tools"].firstMatch.waitForNonExistence(timeout: 120))
        waitForEdit(";rendered=0;preview=proxy;", timeout: 60)
        openDirectoryTool("workshop")
        tapListAction("removeProxy")
        XCTAssertTrue(app.navigationBars["Video tools"].firstMatch.waitForNonExistence(timeout: 30))
        waitForEdit(";rendered=0;preview=original;", timeout: 60)
        openDirectoryTool("workshop")
        captureSample("Video tools")
        tapListAction("applyVideoCopy")
        waitForEdit(";rendered=1;", timeout: 180)
        app.buttons["Undo"].firstMatch.tap()
        waitForEdit(";rendered=0;")
    }

    func testDetachedAudioCleanupAndUndo() throws {
        startSampleEdit()
        switchPage("sound")
        openDirectoryTool("detachSound")
        waitForEdit(";audioSources=clip;")
        let original = try XCTUnwrap(editState.split(separator: ";").first { $0.hasPrefix("aus=") })
        let analysis = app.buttons["Level & beats"].firstMatch
        XCTAssertTrue(analysis.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        analysis.tap()
        let apply = app.buttons["Apply to selected audio"].firstMatch
        XCTAssertTrue(apply.wait(for: \.isHittable, toEqual: true, timeout: 45), editState)
        apply.tap()
        waitForEdit(";audioSources=file;", timeout: 90)
        XCTAssertTrue(editState.split(separator: ";").contains(original), "Cleanup moved or trimmed the audio: \(editState)")
        app.buttons["Undo"].firstMatch.tap()
        waitForEdit(";audioSources=clip;")
        XCTAssertTrue(editState.split(separator: ";").contains(original), editState)
        app.buttons["Undo"].firstMatch.tap()
        waitForEdit(";audioSources=;")
    }

    func testCameraMatchApplyAndUndo() {
        startSampleEdit()
        switchPage("color")
        let original = editState.components(separatedBy: ";").first { $0.hasPrefix("look=") }
        guard let original else { return XCTFail(editState) }
        openDirectoryTool("matchCamera")
        tapListAction("matchReference")
        tapListAction("applyMatch")
        waitForEdit(";look=editor-neutral@")
        let changed = editState.components(separatedBy: ";").first { $0.hasPrefix("look=") }
        XCTAssertEqual(changed?.split(separator: ",").dropFirst().map(String.init),
                       original.split(separator: ",").dropFirst().map(String.init), editState)
        app.buttons["Undo"].firstMatch.tap()
        waitForEdit(";" + original + ";")
    }

    func testFiveModeDirectSelectionAndAdjustments() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        switchPage("finish")
        XCTAssertTrue(app.buttons["stickersTool"].firstMatch.waitForExistence(timeout: 12))
        switchPage("color")
        let adjust = app.buttons["gradeTool"].firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout: 12))
        adjust.tap()
        let slider = app.sliders["grade-light"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 12))
        slider.adjust(toNormalizedSliderPosition: 0.62)
        captureSample("Grade preview")
        app.buttons["Cancel"].firstMatch.tap()
        switchPage("sound")
        XCTAssertFalse(app.buttons["gradeTool"].exists)
        switchPage("cuts")
        XCTAssertTrue(app.buttons["mediaTool"].firstMatch.waitForExistence(timeout: 12))
    }

    func testReopenAndUndoPartialRestore() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["Split"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-2"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Delete"].firstMatch.tap()
        let removed = app.buttons["removedScenes"].firstMatch
        XCTAssertTrue(removed.waitForExistence(timeout: 15))
        let badge = app.descendants(matching: .any)["timeBadge"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        XCTAssertEqual(badge.value as? String, "Deleted")
        captureSample("Deleted time and left dial")
        removed.tap()
        app.buttons["reviewRemovedScene"].firstMatch.tap()
        app.buttons["middleSelection"].firstMatch.tap()
        app.buttons["restoreSelection"].firstMatch.tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        func expectCount(_ n: Int) {
            XCTAssertTrue(removed.waitForExistence(timeout: 30))
            XCTAssertTrue(removed.wait(for: \.label, toEqual: "Removed \(n)", timeout: 10), probe.exists ? probe.label : "missing timeline")
        }
        func reopen() {
            app.buttons["Close"].firstMatch.tap()
            let card = app.buttons["recentProject"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 30))
            app.terminate()
            launch(open: false)
            XCTAssertTrue(card.waitForExistence(timeout: 90))
            card.tap()
            XCTAssertTrue(timeline.waitForExistence(timeout: 90))
        }
        expectCount(2)
        reopen()
        expectCount(2)
        app.buttons["Undo"].firstMatch.tap()
        expectCount(1)
        reopen()
        expectCount(1)
        app.buttons["Redo"].firstMatch.tap()
        expectCount(2)
    }

    /// Opt in only. Uses a public example city, never a location from a person's library.
    private var editState: String {
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        return probe.exists ? probe.label : "editor covered by sheet"
    }

    func testCreatorFolderAfterMissingLink() throws {
        guard ProcessInfo.processInfo.environment["BOKKI_MIXED_CAM_PHOTO"] == "1" else {
            throw XCTSkip("Uses three synthetic Photos assets on the dedicated simulator")
        }
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-creator-fixture", "-creator-folder"]
        app.launch()
        let close = app.buttons["closeCreator"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 90), editState)
        let error = app.staticTexts["creatorStatus"].firstMatch
        XCTAssertFalse(error.exists, error.exists ? error.label : editState)
        XCTAssertTrue(app.buttons["creatorFolder"].firstMatch.label.contains("Connect folder"), editState)
        close.tap()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "project-")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15), editState)
        XCTAssertTrue(first.label.contains("Bangkok folder"), first.label)
        first.tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 90), editState)
        XCTAssertTrue(probe.label.contains("total=7.0000;"), editState)
    }

    func testCreatorFileToSortedEditWithPhotoToggle() throws {
        guard ProcessInfo.processInfo.environment["BOKKI_MIXED_CAM_PHOTO"] == "1" else {
            throw XCTSkip("Uses three synthetic Photos assets on the dedicated simulator")
        }
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-creator-fixture"]
        app.launch()
        let status = app.staticTexts["creatorStatus"].firstMatch
        let open = app.buttons["openCreatorEdit"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 120), status.exists ? status.label : editState)
        let row = app.switches["creatorPhotos"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), editState)
        for value in ["0", "1"] {
            XCTAssertTrue(row.wait(for: \.isEnabled, toEqual: true, timeout: 25), editState)
            if row.value as? String != value {
                let knob = row.switches.firstMatch
                if knob.exists { knob.tap() }
                else { row.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5)).tap() }
            }
            let changed = app.switches.matching(NSPredicate(format: "identifier == %@ AND value == %@", "creatorPhotos", value))
            XCTAssertTrue(changed.firstMatch.waitForExistence(timeout: 10), row.debugDescription)
            XCTAssertTrue(row.wait(for: \.isEnabled, toEqual: true, timeout: 25), editState)
            XCTAssertEqual(row.value as? String, value, editState)
            XCTAssertTrue(open.waitForExistence(timeout: 25), status.exists ? status.label : editState)
        }
        XCTAssertTrue(open.label.contains("Bangkok"), open.label)
        open.tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 120), editState)
        XCTAssertTrue(probe.label.contains("total=7.0000;"), editState)
        XCTAssertTrue(probe.label.contains("ovs=2.000+1.000;"), editState)
        XCTAssertTrue(probe.label.contains("cuts=0.000-3.000,0.000-4.000;"), editState)
        app.buttons["More"].firstMatch.tap()
        let remove = app.descendants(matching: .any)["excludeCreatorPhotos"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 12), editState)
        remove.tap()
        waitForEdit(";ovs=;")
        XCTAssertTrue(probe.label.contains(";page=finish;") && probe.label.contains("total=7.0000;"), editState)
        app.buttons["Undo"].firstMatch.tap()
        waitForEdit(";ovs=2.000+1.000;")
        XCTAssertTrue(probe.label.contains("cuts=0.000-3.000,0.000-4.000;"), editState)
        guard ProcessInfo.processInfo.environment["BOKKI_CREATOR_SAVE"] == "1" else { return }
        app.buttons["exportVideo"].firstMatch.tap()
        let save = app.buttons["startExport"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), editState)
        setCopyOnly(false)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(probe.waitForExistence(timeout: 12), editState)
        XCTAssertTrue(probe.label.contains("ovs=2.000+1.000;"), editState)
        app.buttons["exportVideo"].firstMatch.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 30), editState)
        setCopyOnly(false)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 25), editState)
        save.tap()
        let watch = app.buttons["playSavedVideo"].firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 180), editState)
        watch.tap()
        let duration = app.staticTexts["savedVideoLength"].firstMatch
        XCTAssertTrue(duration.waitForExistence(timeout: 45))
        let seconds = try XCTUnwrap(duration.label.split(separator: " ").compactMap { Double($0) }.first)
        XCTAssertEqual(seconds, 7, accuracy: 0.06)
    }

    func testIncomingMovieCancellationAndDuplicateDelivery() {
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-incoming-sample"]
        app.launch()
        let prompt = app.alerts["Open in BOKKI Editor?"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 100), editState)
        XCTAssertTrue(prompt.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "sample-1.mp4")).firstMatch.exists, editState)
        prompt.buttons["Cancel"].tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 8), editState)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(prompt.exists, editState)
        XCTAssertTrue(app.buttons["trySamples"].firstMatch.isHittable, editState)
    }

    func testIncomingMovieAcceptedIntoPhotosAndTimeline() throws {
        guard ProcessInfo.processInfo.environment["BOKKI_INCOMING_SAVE"] == "1" else {
            throw XCTSkip("Writes one bundled movie to the dedicated simulator")
        }
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-incoming-sample"]
        app.launch()
        let prompt = app.alerts["Open in BOKKI Editor?"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 100), editState)
        prompt.buttons["Add to Photos and edit"].tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 50), editState)
        XCTAssertTrue(probe.label.contains("look=-;") && probe.label.contains("total=5."), editState)
        XCTAssertFalse(prompt.exists, editState)
    }

    func testIncomingMovieAppendsToOpenEditAndCanUndo() throws {
        guard ProcessInfo.processInfo.environment["BOKKI_INCOMING_SAVE"] == "1" else {
            throw XCTSkip("Requires ui-film.mov and writes a sample to the dedicated simulator")
        }
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-open", "0", "-incoming-sample"]
        app.launch()
        let prompt = app.alerts["Open in BOKKI Editor?"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 100), editState)
        XCTAssertTrue(prompt.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "append it")).firstMatch.exists, editState)
        prompt.buttons["Add to Photos and edit"].tap()
        func expectTimeline(_ seconds: String, _ looks: String) {
            let predicate = NSPredicate(format: "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                        "cutlist", "total=" + seconds + ".", "look=" + looks + ";")
            let probe = app.descendants(matching: .any).matching(predicate).firstMatch
            XCTAssertTrue(probe.waitForExistence(timeout: 50), editState)
        }
        expectTimeline("35", "-,-")
        app.buttons["Undo"].firstMatch.tap()
        expectTimeline("30", "-")
        XCTAssertFalse(prompt.exists, editState)
    }

    private func openCameraMatching() {
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-camera-fixture"]
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        switchPage("color")
        app.buttons["More"].firstMatch.tap()
        let details = app.descendants(matching: .any)["cameraInfo"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 12), editState)
        details.tap()
        let count = app.descendants(matching: .any)["cameraMatchCount"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 12), editState)
        XCTAssertTrue(count.label.contains("2 of 6"), "\(count.label) \(editState)")
        let preview = app.descendants(matching: .any)["previewCameraLook"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 12), editState)
        preview.tap()
        let apply = app.buttons["matchCameraLook"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 12), editState)
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 30), editState)
    }

    func testCameraMatchingSkipsProcessedAndConflictingSamples() {
        openCameraMatching()
        let apply = app.buttons["matchCameraLook"].firstMatch
        app.buttons["Original"].firstMatch.tap()
        app.buttons["With look"].firstMatch.tap()
        if !apply.isHittable { app.swipeUp() }
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 12), editState)
        XCTAssertTrue(editState.contains("look=golden_years_film@80,-,-,-,golden_years_film@80,-;"), editState)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(editState.contains("look=-,-,-,-,-,-;"), editState)
    }

    func testCameraStrengthResetAndSingleCut() {
        openCameraMatching()
        app.buttons["Next cut"].firstMatch.tap()
        let only = app.buttons["matchOneCameraLook"].firstMatch
        XCTAssertTrue(only.wait(for: \.isEnabled, toEqual: true, timeout: 30), editState)
        let slider = app.sliders["cameraLookStrength"].firstMatch
        let reset = app.buttons["resetCameraLook"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 10))
        slider.adjust(toNormalizedSliderPosition: 0.35)
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        reset.tap()
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: false, timeout: 10))
        XCTAssertTrue(only.wait(for: \.isEnabled, toEqual: true, timeout: 30), editState)
        if !only.isHittable { app.swipeUp() }
        only.tap()
        XCTAssertTrue(only.waitForNonExistence(timeout: 12), editState)
        XCTAssertTrue(editState.contains("look=-,-,-,-,golden_years_film@80,-;"), editState)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(editState.contains("look=-,-,-,-,-,-;"), editState)
    }

    private func openSpeech(fixture: Bool, narration: Bool = false) {
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"] + (fixture ? ["-speech-fixture"] : [])
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        switchPage(narration ? "sound" : "captions")
        let speech = app.buttons["speechStudio"].firstMatch
        XCTAssertTrue(speech.waitForExistence(timeout: 10), editState)
        if !speech.isHittable { app.scrollViews.containing(.button, identifier: "speechStudio").firstMatch.swipeLeft() }
        speech.tap()
        if narration { return }
        XCTAssertTrue(app.buttons["prepareCaptionAudio"].firstMatch.waitForExistence(timeout: 10), editState)
    }

    private func tapSpeech(_ name: String) {
        let button = app.descendants(matching: .any)[name].firstMatch
        let waitsForAudio = name == "listenSpeech" || name == "generateSpeech"
        var appeared = button.waitForExistence(timeout: waitsForAudio ? 45 : 10)
        if !appeared, waitsForAudio, app.descendants(matching: .any)["preparingCaptionAudio"].firstMatch.exists {
            // Report slow preparation separately from a missing button or a failed export.
            print("Caption audio preparation exceeded 45 seconds")
            appeared = button.waitForExistence(timeout: 75)
        }
        XCTAssertTrue(appeared,
                      "\(name) missing. \(app.staticTexts.allElementsBoundByIndex.prefix(12).map(\.label)) \(editState)")
        if !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isEnabled, "\(name) unavailable. \(editState)")
        button.tap()
    }

    func testCaptionPreviewWithoutKey() {
        openSpeech(fixture: false)
        let toggle = app.switches["captionLayers"].firstMatch
        XCTAssertEqual(toggle.value as? String, "0", editState)
        tapSpeech("prepareCaptionAudio")
        tapSpeech("listenSpeech")
        let generate = app.descendants(matching: .any)["generateSpeech"].firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 5), editState)
        XCTAssertFalse(generate.isEnabled, editState)
        let knob = toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle
        knob.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1", "switch did not turn on. \(toggle.debugDescription) \(editState)")
        XCTAssertTrue(app.buttons["prepareCaptionAudio"].firstMatch.waitForExistence(timeout: 5), editState)
        XCTAssertFalse(app.buttons["listenSpeech"].firstMatch.exists, editState)
        tapSpeech("prepareCaptionAudio")
        tapSpeech("listenSpeech")
        tapSpeech("Close")
        XCTAssertTrue(app.buttons["speechStudio"].firstMatch.waitForExistence(timeout: 10), editState)
    }

    func testOfflineCaptionCancelThenInsert() {
        openSpeech(fixture: true)
        tapSpeech("prepareCaptionAudio")
        tapSpeech("listenSpeech")
        tapSpeech("generateSpeech")
        let dialog = app.alerts.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 10), editState)
        let cancel = dialog.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.exists, "\(dialog.debugDescription) \(editState)")
        cancel.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), editState)
        XCTAssertTrue(app.buttons["listenSpeech"].firstMatch.exists, editState)
        XCTAssertTrue(editState.contains("subs=;"), editState)
        tapSpeech("generateSpeech")
        tapSpeech("Send to ElevenLabs")
        XCTAssertTrue(app.buttons["listenSpeech"].firstMatch.waitForNonExistence(timeout: 15), editState)
        XCTAssertTrue(editState.contains("subs=0.500-1.250"), editState)
    }

    func testOfflineNarrationAtPlayhead() {
        openSpeech(fixture: true, narration: true)
        tapSpeech("loadVoices")
        let field = app.descendants(matching: .any)["speechText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), editState)
        field.tap()
        field.typeText("Welcome")
        tapSpeech("generateSpeech")
        tapSpeech("Send to ElevenLabs")
        tapSpeech("listenSpeech")
        tapSpeech("insertSpeech")
        XCTAssertTrue(app.buttons["insertSpeech"].firstMatch.waitForNonExistence(timeout: 15), editState)
        XCTAssertTrue(editState.contains("aus=2.500+"), editState)
    }

    func testSampleMapThroughReopenAndExport() throws {
        guard ProcessInfo.processInfo.environment["BOKKI_LIVE_MAP"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_BOKKI_LIVE_MAP=1 to request the Jeju City example tiles")
        }
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["mediaTool"].firstMatch.tap()
        app.buttons["insertPlaceCard"].firstMatch.tap()
        let jeju = app.buttons["placeJeju"].firstMatch
        XCTAssertTrue(jeju.waitForExistence(timeout: 10))
        jeju.tap()
        app.buttons["loadPlaceMap"].firstMatch.tap()
        let insert = app.buttons["confirmPlaceCard"].firstMatch
        let list = app.collectionViews.containing(.button, identifier: "loadPlaceMap").firstMatch
        if list.exists { list.swipeUp() }
        XCTAssertTrue(insert.waitForExistence(timeout: 75), "Jeju map did not load. \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        if !insert.isHittable { app.swipeUp() }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Jeju map preview"
        shot.lifetime = .keepAlways
        add(shot)
        insert.tap()
        XCTAssertTrue(insert.waitForNonExistence(timeout: 90))
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        func expectLength(_ seconds: String) {
            XCTAssertTrue(probe.waitForExistence(timeout: 90))
            let predicate = NSPredicate(format: "label CONTAINS %@", "total=\(seconds);")
            let ready = XCTNSPredicateExpectation(predicate: predicate, object: probe)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, probe.label)
        }
        expectLength("33.2500")
        app.buttons["Undo"].firstMatch.tap()
        expectLength("30.2500")
        app.buttons["Redo"].firstMatch.tap()
        expectLength("33.2500")
        app.buttons["Close"].firstMatch.tap()
        let recent = app.buttons["recentProject"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 30))
        recent.tap()
        expectLength("33.2500")
        app.buttons["exportVideo"].firstMatch.tap()
        let reason = app.descendants(matching: .any)["copyReason"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 20))
        XCTAssertTrue(reason.label.contains("maps"), reason.label)
        app.buttons["startExport"].firstMatch.tap()
        let play = app.buttons["playSavedVideo"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 360), probe.exists ? probe.label : "Missing saved movie")
        play.tap()
        let result = app.staticTexts["savedVideoLength"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60))
        let seconds = try XCTUnwrap(result.label.split(separator: " ").compactMap { Double($0) }.first)
        XCTAssertEqual(seconds, 33.25, accuracy: 0.07)
    }

    func testTravelMapRequiresExplicitPreview() {
        launch(open: true)
        XCTAssertTrue(timeline.waitForExistence(timeout: 90))
        let media = app.buttons["mediaTool"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 10))
        media.tap()
        let map = app.buttons["insertPlaceCard"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.tap()
        let load = app.buttons["loadPlaceMap"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        XCTAssertFalse(load.isEnabled)
        let jeju = app.buttons["placeJeju"].firstMatch
        XCTAssertTrue(jeju.waitForExistence(timeout: 10))
        jeju.tap()
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == 'Jeju City'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(load.isEnabled)
        XCTAssertFalse(app.buttons["confirmPlaceCard"].exists)
    }

    private func addArrowWithDing(cancel: Bool = false) {
        switchPage("finish")
        let tool = app.buttons["stickersTool"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10), editState)
        if !tool.isHittable { app.scrollViews.containing(.button, identifier: "stickersTool").firstMatch.swipeLeft() }
        tool.tap()
        let choose = app.buttons["chooseStickerSound"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 12), editState)
        choose.tap()
        let listen = app.buttons["sfxHear-ding"].firstMatch
        XCTAssertTrue(listen.waitForExistence(timeout: 12), editState)
        listen.tap()
        let add = app.buttons["sfxAdd-ding"].firstMatch
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 15), editState)
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 15), editState)
        XCTAssertTrue(app.buttons["clearStickerSound"].firstMatch.waitForExistence(timeout: 10), editState)
        let arrow = app.buttons["sticker-arrow-up"].firstMatch
        XCTAssertTrue(arrow.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        arrow.tap()
        if cancel {
            let stop = app.buttons["cancelStickerInsertion"]
            XCTAssertTrue(stop.waitForExistence(timeout: 20))
            stop.tap()
            XCTAssertTrue(stop.waitForNonExistence(timeout: 30))
            XCTAssertTrue(choose.isEnabled)
            let close = app.buttons["closeStickerShelf"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 15))
            close.tap()
        }
        XCTAssertTrue(choose.waitForNonExistence(timeout: 60), editState)
        XCTAssertTrue(timeline.waitForExistence(timeout: 15), editState)
    }

    func testFreezeKeepsStickerAndSoundWithScene() throws {
        openSpeech(fixture: true)
        tapSpeech("prepareCaptionAudio")
        XCTAssertTrue(app.buttons["listenSpeech"].firstMatch.waitForExistence(timeout: 120), editState)
        tapSpeech("generateSpeech")
        tapSpeech("Send to ElevenLabs")
        XCTAssertTrue(app.buttons["listenSpeech"].firstMatch.waitForNonExistence(timeout: 15), editState)
        XCTAssertTrue(editState.contains("subs=0.500-1.250"), editState)
        addArrowWithDing()
        func reopen() {
            app.buttons["Close"].firstMatch.tap()
            let recent = app.buttons["recentProject"].firstMatch
            XCTAssertTrue(recent.waitForExistence(timeout: 30))
            recent.tap()
            XCTAssertTrue(timeline.waitForExistence(timeout: 90))
        }
        func expect(_ seconds: String, _ position: String) {
            let state = app.descendants(matching: .any)["cutlist"].firstMatch
            let test = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "total=\(seconds);",
                                    "subs=0.500-1.250;ovs=\(position)+2.542;aus=\(position)+1.000;")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: test, object: state)], timeout: 45), .completed, editState)
            XCTAssertFalse(editState.contains("preview couldn't be built"), editState)
        }
        reopen()
        expect("30.2500", "2.500")
        app.buttons["mediaTool"].firstMatch.tap()
        let freeze = app.buttons["insertFreeze"].firstMatch
        XCTAssertTrue(freeze.waitForExistence(timeout: 10), editState)
        freeze.tap()
        expect("33.2500", "5.500")
        app.buttons["Undo"].firstMatch.tap()
        expect("30.2500", "2.500")
        app.buttons["Redo"].firstMatch.tap()
        expect("33.2500", "5.500")
        reopen()
        expect("33.2500", "5.500")
        guard ProcessInfo.processInfo.environment["BOKKI_LIVE_MAP"] == "1" else { return }
        app.buttons["mediaTool"].firstMatch.tap()
        app.buttons["insertPlaceCard"].firstMatch.tap()
        let jeju = app.buttons["placeJeju"].firstMatch
        XCTAssertTrue(jeju.waitForExistence(timeout: 10))
        jeju.tap()
        app.buttons["loadPlaceMap"].firstMatch.tap()
        let insert = app.buttons["confirmPlaceCard"].firstMatch
        let list = app.collectionViews.containing(.button, identifier: "loadPlaceMap").firstMatch
        if list.exists { list.swipeUp() }
        XCTAssertTrue(insert.waitForExistence(timeout: 75), "Jeju map did not load")
        if !insert.isHittable { app.swipeUp() }
        insert.tap()
        XCTAssertTrue(insert.waitForNonExistence(timeout: 90))
        expect("36.2500", "8.500")
        reopen()
        expect("36.2500", "8.500")
        let playPause = app.buttons["playPause"].firstMatch
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        playPause.tap()
        let atArrow = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'stillShown='"), object: probe)
        XCTAssertEqual(XCTWaiter.wait(for: [atArrow], timeout: 20), .completed, editState)
        let shown = try XCTUnwrap(Double(editState.components(separatedBy: "stillShown=").last?.components(separatedBy: "@").first ?? ""))
        XCTAssertTrue((8.5..<11.042).contains(shown), editState)
        playPause.tap()
        XCTAssertFalse(editState.contains("preview couldn't be built"), editState)
        guard ProcessInfo.processInfo.environment["BOKKI_PREVIEW_ONLY"] != "1" else { return }
        app.buttons["exportVideo"].firstMatch.tap()
        let start = app.buttons["startExport"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 25))
        start.tap()
        let play = app.buttons["playSavedVideo"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 360), editState)
        play.tap()
        let length = app.staticTexts["savedVideoLength"].firstMatch
        XCTAssertTrue(length.waitForExistence(timeout: 60))
        let seconds = try XCTUnwrap(length.label.split(separator: " ").compactMap { Double($0) }.first)
        XCTAssertEqual(seconds, 36.25, accuracy: 0.07)
    }

    func testMainPreviewGestures() throws {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["Split"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-2"].firstMatch.waitForExistence(timeout: 30))
        let surface = app.descendants(matching: .any)["framePreview"].firstMatch
        let preview = surface.waitForExistence(timeout: 3) ? surface : app.descendants(matching: .any)["preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertGreaterThan(preview.frame.width, 100)
        XCTAssertGreaterThan(preview.frame.height, 80)
        func state(_ label: String) throws -> [Double] {
            let probe = editState
            let frame = try XCTUnwrap(probe.components(separatedBy: ";framing=").dropFirst().first?.components(separatedBy: ";").first)
            let values = frame.split(separator: ",").compactMap { Double($0) }
            guard values.count == 4 else { throw NSError(domain: "frameProbe", code: 1) }
            print("FRAME-TEST", label, frame, probe.components(separatedBy: ";perf=").dropFirst().first?.components(separatedBy: ";").first ?? "")
            let shot = XCTAttachment(screenshot: preview.screenshot())
            shot.name = label; shot.lifetime = .keepAlways
            add(shot)
            return values
        }
        let original = try state("original")
        let center = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.2, thenDragTo: center.withOffset(CGVector(dx: 36, dy: 22)),
                     withVelocity: .slow, thenHoldForDuration: 0.25)
        let moved = try state("move")
        XCTAssertGreaterThan(moved[0], original[0])
        XCTAssertGreaterThan(moved[1], original[1])
        preview.pinch(withScale: 1.45, velocity: 0.8)
        let larger = try state("enlarge")
        XCTAssertGreaterThan(larger[2], moved[2] + 0.08)
        XCTAssertEqual(larger[3], moved[3], accuracy: 0.01)
        preview.pinch(withScale: 0.62, velocity: -0.8)
        let smaller = try state("shrink")
        XCTAssertLessThan(smaller[2], larger[2] - 0.08)
        XCTAssertEqual(smaller[3], larger[3], accuracy: 0.01)
        preview.rotate(0.4, withVelocity: 0.8)
        let rotated = try state("rotate")
        XCTAssertGreaterThan(abs(rotated[3] - smaller[3]), 4)
        XCTAssertEqual(rotated[2], smaller[2], accuracy: 0.001)
        XCTAssertEqual(rotated[0], moved[0], accuracy: 0.025)
        XCTAssertEqual(rotated[1], moved[1], accuracy: 0.025)
        app.buttons["Undo"].firstMatch.tap()
        let undone = try state("undo")
        XCTAssertEqual(undone[3], smaller[3], accuracy: 0.01)
        XCTAssertEqual(undone[2], smaller[2], accuracy: 0.01)
    }

    func testKoreanLargeTypeFrameAndRecovery() {
        app.launchArguments = ["-lang", "ko", "-ui-test", "-pro", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        selectFirstSource()
        app.buttons["frameTool"].firstMatch.tap()
        let cancel = app.buttons["frameCancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertTrue(cancel.isHittable)
        XCTAssertTrue(app.buttons["frameDone"].firstMatch.isHittable)
        captureSample("Large Korean frame controls")
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        func waitForLayout(landscape: Bool) {
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
                let size = app.frame.size
                return size.width > 0 && size.height > 0 && (size.width > size.height) == landscape
            }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed, editState)
        }
        device.orientation = .landscapeLeft
        waitForLayout(landscape: true)
        XCTAssertTrue(cancel.isHittable)
        let fit = app.buttons["frameFit"].firstMatch
        XCTAssertTrue(fit.isHittable)
        XCTAssertTrue(app.buttons["frameDone"].firstMatch.isHittable)
        XCTAssertGreaterThan(fit.frame.midX, app.frame.midX)
        fit.tap()
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = "Large Korean landscape"
        landscape.lifetime = .keepAlways
        add(landscape)
        device.orientation = .portrait
        waitForLayout(landscape: false)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        app.buttons["분할"].firstMatch.tap()
        app.buttons["삭제"].firstMatch.tap()
        let review = app.buttons["reviewTarget"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        review.tap()
        let arrow = app.buttons["startNextFrame"].firstMatch
        XCTAssertTrue(arrow.waitForExistence(timeout: 15))
        for _ in 0..<4 where !arrow.isHittable { app.swipeUp() }
        XCTAssertTrue(arrow.isHittable)
        arrow.tap()
        let restore = app.buttons["restoreSelection"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        XCTAssertTrue(restore.isHittable)
        captureSample("Large Korean restore selection")
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 10))
    }

    func testFrameScopeCancelAndCommit() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        let frame = app.buttons["frameTool"].firstMatch
        let summary = app.staticTexts["frameScopeSummary"].firstMatch
        let slider = app.sliders["Size"].firstMatch
        func openFrame() {
            if !frame.exists { selectFirstSource() }
            XCTAssertTrue(frame.waitForExistence(timeout: 10))
            frame.tap()
            XCTAssertTrue(slider.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["This cut"].firstMatch.isSelected)
        }
        openFrame()
        let before = slider.value as? String
        slider.adjust(toNormalizedSliderPosition: 0.45)
        XCTAssertNotEqual(before, slider.value as? String)
        app.buttons["All cuts"].firstMatch.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        captureSample("Frame apply range")
        app.buttons["frameCancel"].firstMatch.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
        openFrame()
        XCTAssertEqual(before, slider.value as? String)
        slider.adjust(toNormalizedSliderPosition: 0.4)
        let changed = slider.value as? String
        app.buttons["Same source"].firstMatch.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        app.buttons["frameDone"].firstMatch.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
        openFrame()
        XCTAssertEqual(changed, slider.value as? String)
        app.buttons["frameCancel"].firstMatch.tap()
    }

    func testFrameControlsOnSample() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        selectFirstSource()
        let tool = app.buttons["frameTool"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        tool.tap()
        let fit = app.buttons["frameFit"].firstMatch
        XCTAssertTrue(fit.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["This cut"].firstMatch.isSelected)
        let preview = app.descendants(matching: .any)["framePreview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let start = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        func value(_ name: String) -> String {
            let slider = app.sliders[name].firstMatch
            XCTAssertTrue(slider.exists)
            return slider.value as? String ?? ""
        }
        let x = value("Left / right"), zoom = value("Size"), angle = value("Rotation")
        XCTAssertGreaterThan(preview.frame.width, 100)
        XCTAssertGreaterThan(preview.frame.height, 80)
        start.press(forDuration: 0.25, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertNotEqual(value("Left / right"), x)
        preview.pinch(withScale: 1.4, velocity: 1)
        XCTAssertNotEqual(value("Size"), zoom)
        preview.rotate(0.3, withVelocity: 1)
        XCTAssertNotEqual(value("Rotation"), angle)
        app.buttons["Same source"].firstMatch.tap()
        app.buttons["All cuts"].firstMatch.tap()
        app.buttons["This cut"].firstMatch.tap()
        app.buttons["frameFill"].firstMatch.tap()
        fit.tap()
        app.buttons["Turn 90°"].firstMatch.tap()
        app.sliders["Size"].firstMatch.adjust(toNormalizedSliderPosition: 0.1)
        app.buttons["frameDone"].firstMatch.tap()
        XCTAssertTrue(fit.waitForNonExistence(timeout: 10))
    }

    func testCancelStickerWithSoundLeavesNoLayers() {
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro", "-hold-sticker"]
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        addArrowWithDing(cancel: true)
        XCTAssertTrue(editState.contains("ovs=;aus=;"), editState)
        XCTAssertTrue(editState.contains(";stills=0;"), editState)
    }

    func testStickerWithSoundIsOneEdit() throws {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        addArrowWithDing()
        func expectPair(_ present: Bool) {
            let state = app.descendants(matching: .any)["cutlist"].firstMatch
            // 121 frames at 24 fps, with insertion after frame 60.
            let fragment = present ? "ovs=2.500+2.542;aus=2.500+1.000;" : "ovs=;aus=;"
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", fragment), object: state)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, editState)
            XCTAssertFalse(editState.contains("preview couldn't be built"), editState)
        }
        expectPair(true)
        XCTAssertTrue(editState.contains(";stills=1;"), editState)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Sticker at playhead"
        image.lifetime = .keepAlways
        add(image)
        app.buttons["Undo"].firstMatch.tap()
        expectPair(false)
        app.buttons["Redo"].firstMatch.tap()
        expectPair(true)
        app.buttons["Close"].firstMatch.tap()
        let card = app.buttons["recentProject"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        app.terminate()
        launch(open: false)
        XCTAssertTrue(card.waitForExistence(timeout: 90))
        card.tap()
        XCTAssertTrue(timeline.waitForExistence(timeout: 90))
        expectPair(true)
        XCTAssertTrue(editState.contains(";stills=1;"), editState)
        let reopened = XCTAttachment(screenshot: app.screenshot())
        reopened.name = "Sticker after reopen"
        reopened.lifetime = .keepAlways
        add(reopened)
        app.buttons["Split"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        let removed = app.buttons["removedScenes"].firstMatch
        XCTAssertTrue(removed.waitForExistence(timeout: 10), editState)
        removed.tap()
        app.buttons["reviewRemovedScene"].firstMatch.tap()
        let summary = app.staticTexts["restoredLayers"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10), editState)
        XCTAssertEqual(summary.label, "Overlays 1 · Sounds 1")
        app.buttons["middleSelection"].firstMatch.tap()
        XCTAssertEqual(summary.label, "Overlays 1 · Sounds 1")
        app.buttons["restoreSelection"].firstMatch.tap()
        XCTAssertTrue(removed.wait(for: \.label, toEqual: "Removed 2", timeout: 20), editState)
        XCTAssertTrue(editState.contains(";stills=1;"), editState)
        let control = app.buttons["playPause"].firstMatch
        let start = try XCTUnwrap(editState.split(separator: ";").first { $0.hasPrefix("playhead=") })
        control.tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT (label CONTAINS %@)", String(start) + ";"), object: probe)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 15), .completed, editState)
        control.tap()
        XCTAssertFalse(editState.contains("preview couldn't be built"), editState)

        // The editable package carries the two trimmed pieces and the original
        // sound. Verify the disclosure without starting an iCloud transfer.
        app.buttons["Close"].firstMatch.tap()
        let all = app.buttons["See all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        // A row can appear in the accessibility tree before the sheet has finished presenting.
        XCTAssertTrue(app.buttons["closeProjects"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let newest = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 15))
        let row = app.buttons[newest.identifier].firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10), editState)
        row.press(forDuration: 1.5)
        let handoff = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label CONTAINS %@",
                                                       "projectExportFinalier", "Export as FINALiER project")).firstMatch
        XCTAssertTrue(handoff.waitForExistence(timeout: 15), app.buttons.allElementsBoundByIndex.map(\.label).description)
        handoff.tap()
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'full originals'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        for phrase in ["original sound", "2 deleted cuts", "overlays (1)", "added sounds (1)", "Save in the editor"] {
            XCTAssertTrue(notice.label.contains(phrase), notice.label)
        }
        let dialog = app.alerts.firstMatch
        let cancel = dialog.buttons["cancelFinalierExport"].firstMatch
        let dismiss = cancel.exists ? cancel : dialog.buttons["Cancel"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10), dialog.debugDescription)
        dismiss.tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: 10))
        XCTAssertTrue(row.exists)
    }

    func testTipsStayOffAfterRelaunchAndCanBeReenabled() {
        launch(open: false)
        func settingsSwitch() -> XCUIElement {
            let more = app.buttons["More"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 90))
            more.tap()
            let settings = app.buttons["Settings"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            settings.tap()
            let toggle = app.switches["showHintsToggle"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 12))
            return toggle
        }
        func setTips(_ enabled: Bool, _ toggle: XCUIElement) {
            let value = enabled ? "1" : "0"
            if toggle.value as? String != value {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                XCTAssertEqual(toggle.value as? String, value)
            }
            app.buttons["closeSettings"].firstMatch.tap()
        }
        let toggle = settingsSwitch()
        let wasOn = toggle.value as? String == "1"
        setTips(true, toggle)
        app.buttons["trySamples"].firstMatch.tap()
        let skip = app.buttons["skipLesson"].firstMatch
        XCTAssertTrue(skip.waitForExistence(timeout: 120))
        skip.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 12), editState)
        app.buttons["Hide tips"].firstMatch.tap()
        app.buttons["Turn off tips"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Turn off tips"].firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertTrue(hint.waitForNonExistence(timeout: 12), editState)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["recentProject"].firstMatch.waitForExistence(timeout: 30))
        app.terminate()
        launch(open: false)
        let card = app.buttons["recentProject"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 90))
        card.tap()
        XCTAssertTrue(timeline.waitForExistence(timeout: 90))
        XCTAssertFalse(hint.exists, editState)
        app.buttons["Close"].firstMatch.tap()
        let reopened = settingsSwitch()
        XCTAssertEqual(reopened.value as? String, "0")
        setTips(true, reopened)
        card.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 90), editState)
        if !wasOn {
            app.buttons["Close"].firstMatch.tap()
            setTips(false, settingsSwitch())
        }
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

extension GuideUITests {
    func testRemovedSceneCanBeReviewedBeforeRestore() {
        let editor = XCUIApplication()
        editor.launchArguments = ["-lang", "en", "-ui-test", "-open", "0", "-demo"]
        editor.launch()
        let removed = editor.buttons["removedScenes"]
        XCTAssertTrue(removed.waitForExistence(timeout: 90))
        removed.tap()
        let scene = editor.buttons["reviewRemovedScene"].firstMatch
        XCTAssertTrue(scene.waitForExistence(timeout: 8))
        scene.tap()
        let restore = editor.buttons["restoreScene"]
        XCTAssertTrue(restore.waitForExistence(timeout: 8))
        editor.buttons["playRemovedSelection"].tap()
        let compare = editor.buttons["compareRestoration"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10))
        compare.tap()
        XCTAssertTrue(editor.buttons["repeatComparison"].waitForExistence(timeout: 20))
        editor.buttons["After"].tap()
        XCTAssertTrue(editor.buttons["After"].isSelected)
        editor.buttons["closeComparison"].tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        restore.tap()
        XCTAssertTrue(removed.waitForNonExistence(timeout: 8))
    }
}
