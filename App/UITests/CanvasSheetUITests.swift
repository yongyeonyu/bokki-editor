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
        match.switches.firstMatch.exists ? match.switches.firstMatch.tap() : match.tap()
        XCTAssertEqual(match.value as? String, "0", "the switch did not turn off")
        XCTAssertTrue(app.buttons["Square 1:1"].waitForExistence(timeout: 5), "the frame choices did not appear")
        app.buttons["Square 1:1"].tap()
        app.buttons["Start"].tap()
        let kept = expectation(for: NSPredicate(format: "label CONTAINS 'out=square/hd1080/fit'"), evaluatedWith: cutlist)
        wait(for: [kept], timeout: 10)
        // back to matching the first video: nothing is chosen any more
        chip.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertEqual(match.value as? String, "0", "the sheet forgot the choice")
        match.switches.firstMatch.exists ? match.switches.firstMatch.tap() : match.tap()
        app.buttons["Start"].tap()
        let cleared = expectation(for: NSPredicate(format: "label CONTAINS 'out=-'"), evaluatedWith: cutlist)
        wait(for: [cleared], timeout: 10)
    }
}
