import XCTest

/// The empty editor offers the bundled samples: one tap puts the six sample videos into Photos (once) and opens them
/// joined, in order. Runs against any library; the samples are added to it the first time.
final class SampleVideosUITests: XCTestCase {
    func testSampleVideosOpenJoinedInTheEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lang", "en", "-ui-test", "-pro"]
        app.launch()

        // a fresh install asks for Photos access (at launch, or when the samples are added): full access is given
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func allowPhotos(_ timeout: TimeInterval) {
            let full = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Allow Full Access", "전체 접근 허용", "Allow Access to All Photos", "모든 사진에 대한 접근 허용"])).firstMatch
            if full.waitForExistence(timeout: timeout) { full.tap() }
        }
        let samples = app.buttons["trySamples"].firstMatch
        let gate = app.buttons["Allow photo access"].firstMatch
        if !samples.waitForExistence(timeout: 20), gate.exists {
            gate.tap()
            allowPhotos(10)
        }
        XCTAssertTrue(samples.waitForExistence(timeout: 60), "the empty editor offers the samples")
        samples.tap()
        allowPhotos(5)

        let cutlist = app.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(cutlist.waitForExistence(timeout: 60))
        let deadline = Date().addingTimeInterval(150)   // six videos into Photos and through the add: slow on a busy Mac
        func order() -> [Substring] {
            cutlist.label.split(separator: ";").first { $0.hasPrefix("order=") }?.dropFirst("order=".count).split(separator: ",") ?? []
        }
        while Date() < deadline && order().count < 6 { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(order().count, 6, "six sample videos joined: \(cutlist.label)")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video 6,'")).firstMatch.exists, "a tile for each")
    }
}
