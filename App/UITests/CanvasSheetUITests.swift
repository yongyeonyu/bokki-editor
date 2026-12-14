import XCTest

/// The frame sheet ("New edit", also behind the size chip): the "Match the first video" switch turns off, the choice
/// below it is kept, and the project remembers it (`out=` in the probe is what is saved with the project).
final class CanvasSheetUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testTurningMatchOffChoosesAFrameAndTheProjectKeepsIt() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test"]
        app.launch()
        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(cutlist.waitForExistence(timeout: 60), "the editor never appeared")
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS 'cuts=0.000-30'"), evaluatedWith: cutlist)], timeout: 60)
        let chip = app.descendants(matching: .any)["frameChip"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 30), "no frame chip: \(app.buttons.allElementsBoundByIndex.prefix(12).map { $0.identifier + "/" + $0.label })")
        XCTAssertTrue(cutlist.label.contains("out=-"), "a new edit starts with no chosen frame: \(cutlist.label)")
        chip.tap()
        let match = app.switches["Match the first video"]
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
        XCTAssertTrue(app.buttons["Square 1:1"].waitForExistence(timeout: 5), "the frame choices did not appear")
        app.buttons["Square 1:1"].tap()
        app.buttons["Fill (crop)"].tap()
        app.buttons["Start"].tap()
        let kept = expectation(for: NSPredicate(format: "label CONTAINS 'out=square/hd1080/fill'"), evaluatedWith: cutlist)
        wait(for: [kept], timeout: 10)
        // back to matching the first video: nothing is chosen any more, the fill left from the square included
        chip.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertEqual(match.value as? String, "0", "the sheet forgot the choice")
        flip(match, to: "1")
        app.buttons["Start"].tap()
        let cleared = expectation(for: NSPredicate(format: "label CONTAINS 'out=-'"), evaluatedWith: cutlist)
        wait(for: [cleared], timeout: 10)
    }

    /// "Small file" in the export sheet is for that one file: the edit does not open small next time (`out=` stays `-`).
    func testSmallFileInTheExportSheetIsNotKeptWithTheEdit() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test"]
        app.launch()
        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(cutlist.waitForExistence(timeout: 60), "the editor never appeared")
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS 'cuts=0.000-30'"), evaluatedWith: cutlist)], timeout: 60)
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
