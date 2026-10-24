import XCTest

/// The five controls under the preview: « ‹ ▶ › ». They are the only way to move the playhead by one
/// frame, and they had no test until the row was rebuilt out of `BKTransportButton`.
///
/// Read back through the test-only "cutlist" element, like `TimelineGestureUITests` does — the row
/// itself only reports what it did through the playhead it moved.
final class TransportUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-open", "0", "-ui-test", "-pro"]
        app.launch()
    }

    private var cutlist: XCUIElement { app.descendants(matching: .any)["cutlist"].firstMatch }

    /// The playhead in seconds, parsed out of the cut list's label.
    private func playhead() -> Double {
        for part in cutlist.label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == "playhead" { return Double(kv[1]) ?? -1 }
        }
        return -1
    }

    /// The play button's label is its state: "Play" while paused, "Pause" while running.
    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 5) -> Bool {
        XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: element)],
                         timeout: timeout) == .completed
    }

    func testTransportStepsOneFrameAndTogglesPlay() {
        XCTAssertTrue(cutlist.waitForExistence(timeout: 60), "the editor never appeared")

        let play = app.buttons["playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "the transport row is shown")
        XCTAssertTrue(waitForLabel(play, "Play"), "the editor starts paused")

        let start = playhead()
        XCTAssertGreaterThanOrEqual(start, 0, "the cut list reported a playhead")

        app.buttons["frameForward"].tap()
        let stepped = playhead()
        XCTAssertGreaterThan(stepped, start, "one frame forward moves the playhead")
        XCTAssertLessThan(stepped - start, 0.2, "and by a frame, not by a jump")

        app.buttons["frameBack"].tap()
        XCTAssertEqual(playhead(), start, accuracy: 0.001, "one frame back returns to where it was")

        play.tap()
        XCTAssertTrue(waitForLabel(play, "Pause"), "tapping play starts playback")
        play.tap()
        XCTAssertTrue(waitForLabel(play, "Play"), "tapping pause stops it again")
    }
}
