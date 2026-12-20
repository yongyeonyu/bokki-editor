import XCTest

/// Open all six bundled movies without granting photo access or adding source media to Photos.
final class SampleVideosUITests: XCTestCase {
    func testSampleVideosOpenJoinedInTheEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"]
        app.launch()

        let samples = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(samples.waitForExistence(timeout: 120), "the empty editor offers samples without a permission gate")
        samples.tap()
        XCTAssertTrue(app.staticTexts["sampleStep-1"].firstMatch.waitForExistence(timeout: 150))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "the walkthrough must work without granting access")

        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(cutlist.waitForExistence(timeout: 60))
        let deadline = Date().addingTimeInterval(150)
        func order() -> [Substring] {
            cutlist.label.split(separator: ";").first { $0.hasPrefix("order=") }?.dropFirst("order=".count).split(separator: ",") ?? []
        }
        while Date() < deadline && order().count < 6 { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(order().count, 6, "six sample videos joined: \(cutlist.label)")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video 6,'")).firstMatch.exists, "a tile for each")
    }
}
