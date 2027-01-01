import XCTest

/// A portrait video stored sideways with a rotation (as iPhones film) stands upright in the preview when it is the first
/// video of an empty edit (owner, 2026-12-03). Needs `Tests/Fixtures/clips/ui-portrait-rotated.mov` (7 s) in the library.
final class RotatedVideoUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testAPortraitVideoAddedToAnEmptyEditStandsUpright() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-ui-test", "-portrait-fixture"]
        app.launch()
        let add = app.descendants(matching: .any)["addFirstVideos"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 60), "the editor never appeared")
        add.tap()
        let cells = app.descendants(matching: .any).matching(identifier: "asset-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 60))
        let film = cells.matching(NSPredicate(format: "value == 'portrait-fixture'")).firstMatch
        for _ in 0..<24 {
            if film.exists && film.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(film.wait(for: \.isHittable, toEqual: true, timeout: 10), "ui-portrait-rotated.mov not found")
        film.tap()
        XCTAssertTrue(app.buttons["mergeVideos"].waitForExistence(timeout: 10))
        app.buttons["mergeVideos"].tap()
        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        let added = expectation(for: NSPredicate(format: "label CONTAINS 'cuts=0.000-7.0'"), evaluatedWith: cutlist)
        wait(for: [added], timeout: 40)
        XCTAssertTrue(cutlist.label.contains("frame=360x640"), "the preview lies on its side: \(cutlist.label)")
    }
}
