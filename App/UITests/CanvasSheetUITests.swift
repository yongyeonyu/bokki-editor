import XCTest

/// The frame sheet (behind the size chip): the "autoFrame" switch turns off, the choice
/// below it is kept, and the project remembers it (`out=` in the probe is what is saved with the project).
final class CanvasSheetUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func openSamples() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"]
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 120))
        sample.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 30))
        return (app, probe)
    }

    private func selectSquare(_ app: XCUIApplication) {
        let shape = app.buttons["frameShape"].firstMatch
        XCTAssertTrue(shape.waitForExistence(timeout: 10))
        shape.tap()
        let square = app.buttons["Square 1:1"].firstMatch
        XCTAssertTrue(square.waitForExistence(timeout: 10))
        square.tap()
        XCTAssertTrue(app.buttons["Fill (crop)"].firstMatch.waitForExistence(timeout: 10))
    }

    func testFramingDraftAndIndividualClipAfterReopen() throws {
        let (app, probe) = openSamples()
        let chip = app.descendants(matching: .any)["frameChip"].firstMatch
        let auto = app.switches["autoFrame"].firstMatch
        let first = app.buttons["frameExample-1"].firstMatch
        let warning = app.descendants(matching: .any)["frameCropWarning"].firstMatch
        func chooseSquare() {
            chip.tap()
            XCTAssertTrue(auto.waitForExistence(timeout: 12))
            XCTAssertEqual(auto.value as? String, "1")
            (auto.switches.firstMatch.exists ? auto.switches.firstMatch : auto).tap()
            selectSquare(app)
            app.buttons["Fill (crop)"].tap()
            XCTAssertTrue(warning.waitForExistence(timeout: 6))
            XCTAssertTrue(warning.label.contains("44%") && warning.label.contains("6 clips"), warning.label)
            first.tap()
            XCTAssertTrue(first.label.contains("Fit"), first.label)
            XCTAssertTrue(warning.label.contains("5 clips"), warning.label)
        }
        chooseSquare()
        app.buttons["cancelFrame"].tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        XCTAssertTrue(probe.label.contains("out=-"), probe.label)
        chooseSquare()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Individual framing"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["applyFrame"].tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        XCTAssertTrue(probe.label.contains("out=square/hd1080/fill"), probe.label)
        app.buttons["Close"].firstMatch.tap()
        let recent = app.buttons["recentProject"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 30))
        recent.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 100))
        chip.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.label.contains("Fit"), first.label)
        XCTAssertTrue(warning.label.contains("5 clips"), warning.label)
        app.buttons["resetFrameOverrides"].tap()
        XCTAssertTrue(warning.label.contains("6 clips"), warning.label)
        app.buttons["cancelFrame"].tap()
        let play = app.buttons["playPause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        let start = try XCTUnwrap(Double(probe.label.components(separatedBy: "playhead=")[1].components(separatedBy: ";")[0]))
        play.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(probe.label.contains("preview couldn't be built"), probe.label)
        XCTAssertTrue(probe.label.contains("frame=720x720"), probe.label)
        let time = try XCTUnwrap(Double(probe.label.components(separatedBy: "playhead=")[1].components(separatedBy: ";")[0]))
        XCTAssertGreaterThan(time, start + 0.5, probe.label)
        let fitted = XCTAttachment(screenshot: app.screenshot())
        fitted.name = "Square fitted"
        fitted.lifetime = .keepAlways
        add(fitted)
        Thread.sleep(forTimeInterval: 1.8)
        let filled = XCTAttachment(screenshot: app.screenshot())
        filled.name = "Square filled"
        filled.lifetime = .keepAlways
        add(filled)
        play.tap()
        app.buttons["exportVideo"].firstMatch.tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 20), probe.label)
        XCTAssertTrue(warning.label.contains("5 clips"), warning.label)
        app.buttons["reviewFrame"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.label.contains("Fit"), first.label)
    }

    func testTurningMatchOffChoosesAFrameAndTheProjectKeepsIt() throws {
        let (app, cutlist) = openSamples()
        let chip = app.descendants(matching: .any)["frameChip"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 30), "no frame chip: \(app.buttons.allElementsBoundByIndex.prefix(12).map { $0.identifier + "/" + $0.label })")
        XCTAssertTrue(cutlist.label.contains("out=-"), "a new edit starts with no chosen frame: \(cutlist.label)")
        chip.tap()
        let match = app.switches["autoFrame"]
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertEqual(match.value as? String, "1")
        func flip(_ sw: XCUIElement, to target: String) {
            let knob = sw.switches.firstMatch.exists ? sw.switches.firstMatch : sw
            knob.tap()
            if (sw.value as? String) == target { return }
            // iPadOS 27 Liquid Glass UISwitch in a sheet: a 0.05s center tap can be ignored; tap the open side or drag the thumb
            let openSide = CGVector(dx: target == "0" ? 0.2 : 0.8, dy: 0.5)
            knob.coordinate(withNormalizedOffset: openSide).tap()
            if (sw.value as? String) == target { return }
            let from = knob.coordinate(withNormalizedOffset: CGVector(dx: target == "0" ? 0.8 : 0.2, dy: 0.5))
            let to = knob.coordinate(withNormalizedOffset: openSide)
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        flip(match, to: "0")
        XCTAssertEqual(match.value as? String, "0", "the switch did not turn off (frame=\(match.frame), knob=\(match.switches.firstMatch.frame))")
        selectSquare(app)
        app.buttons["Fill (crop)"].tap()
        app.buttons["applyFrame"].tap()
        let kept = expectation(for: NSPredicate(format: "label CONTAINS 'out=square/hd1080/fill'"), evaluatedWith: cutlist)
        wait(for: [kept], timeout: 10)
        // back to matching the first video: nothing is chosen any more, the fill left from the square included
        chip.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertEqual(match.value as? String, "0", "the sheet forgot the choice")
        flip(match, to: "1")
        app.buttons["applyFrame"].tap()
        let cleared = expectation(for: NSPredicate(format: "label CONTAINS 'out=-'"), evaluatedWith: cutlist)
        wait(for: [cleared], timeout: 10)
    }

    /// "Small file" in the export sheet is for that one file: the edit does not open small next time (`out=` stays `-`).
    func testSmallFileInTheExportSheetIsNotKeptWithTheEdit() throws {
        let (app, cutlist) = openSamples()
        app.buttons["exportVideo"].tap()
        let small = app.buttons["exportChoice-small"].firstMatch
        XCTAssertTrue(small.waitForExistence(timeout: 15), "the export sheet did not open")
        small.tap()
        XCTAssertTrue(small.isSelected, "the tapped way is the chosen one")
        Thread.sleep(forTimeInterval: 1)          // the choice is saved (or not) on the main actor right after the tap
        XCTAssertTrue(cutlist.label.contains("out=-"), "the export sheet's small file was kept with the edit: \(cutlist.label)")
        // put the file type back (the small file chose MP4, an app-wide setting)
        app.buttons["exportChoice-original"].firstMatch.tap()
    }
}

extension CanvasSheetUITests {
    /// Simulator only. Seed the library with the three sample derivatives
    /// described in docs/TESTING.md, then opt in with TEST_RUNNER_BOKKI_MIXED_PICKER=1.
    func testMixedPickerToSavedMovie() throws {
        guard ProcessInfo.processInfo.environment["BOKKI_MIXED_PICKER"] == "1" else {
            throw XCTSkip("Requires a dedicated seeded photo library")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "ko", "-ui-test", "-pro"]
        app.launch()
        let start = app.descendants(matching: .any)["startWithScenes"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 120))
        start.tap()
        // The system picker is hosted out of process. On this simulator
        // the grid is not in the application's XCUI element tree.
        func tap(_ x: Double, _ y: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        // Give the remote picker time to finish its first library fetch on a cold launch.
        Thread.sleep(forTimeInterval: 6)
        for x in [0.16, 0.50, 0.83] {
            tap(x, 0.22)
            Thread.sleep(forTimeInterval: 0.4)
        }
        capture("Ordered selection")
        tap(0.90, 0.115)
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        func expect(_ text: String, timeout: Double = 30) {
            let test = NSPredicate(format: "label CONTAINS %@", text)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: test, object: probe)], timeout: timeout),
                           .completed, probe.exists ? probe.label : "missing timeline")
        }
        expect("total=10.0000;")
        expect("frame=1280x720")
        expect("cuts=0.000-3.000,0.000-3.000,0.000-4.000")
        let chip = app.descendants(matching: .any)["frameChip"].firstMatch
        chip.tap()
        let photo = app.buttons["frameExample-2"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        let warning = app.descendants(matching: .any)["frameCropWarning"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        XCTAssertTrue(warning.label.contains("68%"), warning.label)
        capture("Mixed frame guide")
        app.buttons["applyFrame"].firstMatch.tap()
        app.buttons["닫기"].firstMatch.tap()
        let recent = app.buttons["recentProject"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 20))
        recent.tap()
        expect("frame=1280x720")
        if ProcessInfo.processInfo.environment["BOKKI_MIXED_CAM_PHOTO"] == "1" {
            app.buttons["더 보기"].firstMatch.tap()
            let info = app.descendants(matching: .any)["cameraInfo"].firstMatch
            XCTAssertTrue(info.waitForExistence(timeout: 12), probe.label)
            info.tap()
            let count = app.descendants(matching: .any)["cameraMatchCount"].firstMatch
            XCTAssertTrue(count.waitForExistence(timeout: 12))
            XCTAssertTrue(count.label.contains("3개 컷 중 1개"), count.label)
            let button = app.descendants(matching: .any)["previewCameraLook"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 12))
            capture("CAM photo after reopen")
            button.tap()
            let apply = app.buttons["matchCameraLook"].firstMatch
            XCTAssertTrue(apply.waitForExistence(timeout: 12))
            XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 30))
            XCTAssertTrue(app.navigationBars["Hanoi"].firstMatch.exists)
            capture("CAM photo look")
            if !apply.isHittable { app.swipeUp() }
            apply.tap()
            expect("look=-,hanoi_90s@65,-;")
            app.buttons["되돌리기"].firstMatch.tap()
            expect("look=-,-,-;")
            return
        }
        let play = app.buttons["playPause"].firstMatch
        play.tap()
        Thread.sleep(forTimeInterval: 1)
        capture("Rotated video")
        expect("clip=1;", timeout: 7)
        capture("Photo filling frame")
        expect("clip=2;", timeout: 6)
        capture("Landscape video")
        play.tap()
        app.buttons["exportVideo"].firstMatch.tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 20))
        XCTAssertTrue(warning.label.contains("68%"), warning.label)
        if ProcessInfo.processInfo.environment["BOKKI_MIXED_COMPAT"] == "1" {
            let toggle = app.descendants(matching: .any)["copyOnly"].firstMatch
            let share = app.buttons["shareH264"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 10))
            if !share.isHittable {
                let bar = app.navigationBars.firstMatch
                bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)))
            }
            XCTAssertTrue(share.waitForExistence(timeout: 10))
            toggle.tap()
            XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: false, timeout: 10))
            toggle.tap()
            XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            share.tap()
            XCTAssertTrue(share.isSelected)
            capture("Sharing MP4")
        }
        guard ProcessInfo.processInfo.environment["BOKKI_MIXED_SAVE"] == "1" else { return }
        app.buttons["startExport"].firstMatch.tap()
        let saved = app.buttons["playSavedVideo"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 180), probe.exists ? probe.label : "No saved video")
        saved.tap()
        let length = app.staticTexts["savedVideoLength"].firstMatch
        XCTAssertTrue(length.waitForExistence(timeout: 40))
        XCTAssertTrue(length.label.contains("10"), length.label)
    }
}
