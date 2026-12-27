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

    func testToolSearchOpensFilter() {
        launch(open: false)
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        app.buttons["toolDirectory"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        captureSample("Editing tools")
        search.tap()
        search.typeText("Filter")
        let filter = app.buttons["directory-look"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["directory-split"].exists)
        filter.tap()
        XCTAssertTrue(app.buttons["lookNone"].firstMatch.waitForExistence(timeout: 10))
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
                let knob = row.switches.firstMatch.exists ? row.switches.firstMatch : row
                // Target the requested side of the switch, not the centre of the list row.
                knob.coordinate(withNormalizedOffset: CGVector(dx: value == "1" ? 0.8 : 0.2, dy: 0.5)).tap()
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
        XCTAssertTrue(probe.label.contains("ovs=;") && probe.label.contains("total=7.0000;"), editState)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(probe.label.contains("ovs=2.000+1.000;"), editState)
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

    private func openSpeech(fixture: Bool) {
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"] + (fixture ? ["-speech-fixture"] : [])
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        let speech = app.buttons["speechStudio"].firstMatch
        XCTAssertTrue(speech.waitForExistence(timeout: 10), editState)
        speech.tap()
        XCTAssertTrue(app.buttons["prepareCaptionAudio"].firstMatch.waitForExistence(timeout: 10), editState)
    }

    private func tapSpeech(_ name: String) {
        let button = app.descendants(matching: .any)[name].firstMatch
        var appeared = button.waitForExistence(timeout: name == "listenSpeech" ? 45 : 10)
        if !appeared, name == "listenSpeech", app.descendants(matching: .any)["preparingCaptionAudio"].firstMatch.exists {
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
        openSpeech(fixture: true)
        tapSpeech("Narrator")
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

    private func addArrowWithDing() {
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
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 15), editState)
        XCTAssertTrue(app.buttons["clearStickerSound"].firstMatch.waitForExistence(timeout: 10), editState)
        let arrow = app.buttons["sticker-arrow-up"].firstMatch
        XCTAssertTrue(arrow.wait(for: \.isHittable, toEqual: true, timeout: 15), editState)
        arrow.tap()
        XCTAssertTrue(choose.waitForNonExistence(timeout: 60), editState)
        XCTAssertTrue(timeline.waitForExistence(timeout: 15), editState)
    }

    func testFreezeKeepsStickerAndSoundWithScene() throws {
        openSpeech(fixture: true)
        tapSpeech("prepareCaptionAudio")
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
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10), editState)
        row.press(forDuration: 1.2)
        let handoff = app.buttons["Export as FINALiER project"].firstMatch
        XCTAssertTrue(handoff.waitForExistence(timeout: 10))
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
        XCTAssertTrue(restore.exists)
        restore.tap()
        XCTAssertTrue(removed.waitForNonExistence(timeout: 8))
    }
}
