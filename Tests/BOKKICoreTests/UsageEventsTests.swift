import XCTest
@testable import BOKKICore

/// What the anonymous usage events may carry (`UsageEvents`, App/README.md "분석").
final class UsageEventsTests: XCTestCase {
    func testNoTokenOrATestRunSendsNothing() {
        let recorder = UsageRecorder()
        let reporter = UsageReporter()
        XCTAssertFalse(reporter.start(token: UsageEvents.projectToken(from: ""), underTest: false, sink: recorder))
        XCTAssertFalse(reporter.start(token: UsageEvents.projectToken(from: "$(POSTHOG_API_KEY)"), underTest: false, sink: recorder))
        XCTAssertFalse(reporter.start(token: UsageEvents.projectToken(from: nil), underTest: false, sink: recorder))
        XCTAssertFalse(reporter.start(token: "phc_test", underTest: true, sink: recorder), "never under XCTest")
        reporter.send(.appOpen, ["launch_ms": 300])
        reporter.send(.featureUsed, ["feature": "cut", "action": "split", "result": "ok"])
        XCTAssertTrue(recorder.events.isEmpty)
        XCTAssertTrue(reporter.start(token: "phc_test", underTest: false, sink: recorder))
        reporter.send(.appOpen, ["launch_ms": 300])
        XCTAssertEqual(recorder.events.map(\.name), ["app_open"])
    }

    func testOnlyListedKeysAndPlainValuesPass() {
        let recorder = UsageRecorder()
        let reporter = UsageReporter()
        reporter.startForTesting(sink: recorder)
        reporter.common = ["app": UsageEvents.appName, "schema": UsageEvents.schema, "locale": "ko"]
        reporter.send(.featureUsed, [
            "feature": "text", "action": "add", "result": "ok",
            "value_bucket": UsageEvents.textLengthBucket("안녕하세요 여러분"),
            "text": "안녕하세요 여러분",                      // not a listed key
            "project_name": "Edit Dec 9",                   // not a listed key
            "resolution": "/var/mobile/Media/DCIM/IMG_0001.MOV", // a listed key holding a path
            "container": "IMG_0001.MOV",                    // a listed key holding a file name
            "error_type": "a sentence with spaces",
        ])
        let sent = recorder.events.first?.properties ?? [:]
        XCTAssertEqual(Set(sent.keys), ["app", "schema", "locale", "feature", "action", "result", "value_bucket"])
        XCTAssertEqual(sent["value_bucket"] as? String, "1-10")
        XCTAssertEqual(UsageEvents.admit(event: "$screen", properties: ["$screen_name": "EditorView"]) == nil, true)
        let sdk = UsageEvents.admit(event: "perf", properties: ["$device_name": "Someone's iPhone", "$os_version": "27.2", "duration_ms": 1200])
        XCTAssertNil(sdk?["$device_name"], "the device's name is personal")
        XCTAssertEqual(sdk?["$os_version"] as? String, "27.2")
    }

    func testEventsOutsideTheListAreDropped() {
        XCTAssertNil(UsageEvents.admit(event: "$autocapture", properties: [:]))
        XCTAssertNil(UsageEvents.admit(event: "Application Opened", properties: [:]))
        XCTAssertNil(UsageEvents.admit(event: "feature_used", properties: ["feature": "cut", "action": "rename"]), "an action not listed")
        XCTAssertNil(UsageEvents.admit(event: "feature_used", properties: ["feature": "share", "action": "start"]), "a feature not listed")
        XCTAssertNil(UsageEvents.admit(event: "feature_used", properties: ["feature": "cut", "action": "split", "result": "maybe"]))
        XCTAssertNil(UsageEvents.admit(event: "screen_view", properties: ["screen": "EditorView"]), "a view's type name")
        XCTAssertNotNil(UsageEvents.admit(event: "screen_view", properties: ["screen": "editor", "from_screen": "home"]))
        XCTAssertNotNil(UsageEvents.admit(event: "feature_used", properties: ["feature": "export", "action": "finish", "result": "ok"]))
    }

    func testTheRateLimitSparesOpenAndScreenEvents() {
        let recorder = UsageRecorder()
        let reporter = UsageReporter(perMinute: 3)
        reporter.startForTesting(sink: recorder)
        let now = Date()
        for _ in 0..<5 { reporter.send(.featureUsed, ["feature": "undo", "action": "undo", "result": "ok"], now: now) }
        reporter.send(.screenView, ["screen": "editor"], now: now)
        XCTAssertEqual(recorder.events.filter { $0.name == "feature_used" }.count, 3)
        XCTAssertEqual(recorder.events.filter { $0.name == "screen_view" }.count, 1)
        reporter.send(.featureUsed, ["feature": "undo", "action": "redo", "result": "ok"], now: now.addingTimeInterval(61))
        XCTAssertEqual(recorder.events.filter { $0.name == "feature_used" }.count, 4, "a new minute")
    }

    func testBucketsAndErrors() {
        XCTAssertEqual(UsageEvents.countBucket(0), "0")
        XCTAssertEqual(UsageEvents.countBucket(3), "2-5")
        XCTAssertEqual(UsageEvents.countBucket(40), "21+")
        XCTAssertEqual(UsageEvents.durationBucket(seconds: 45), "~1m")
        XCTAssertEqual(UsageEvents.sizeBucket(bytes: 250_000_000), "<1GB")
        XCTAssertEqual(UsageEvents.resolutionBucket(width: 1920, height: 1080), "1080p")
        XCTAssertEqual(UsageEvents.resolutionBucket(width: 2160, height: 3840), "2160p")
        let error = NSError(domain: NSCocoaErrorDomain, code: 260, userInfo: [NSLocalizedDescriptionKey: "The file “IMG_0001.MOV” couldn’t be opened."])
        let props = UsageEvents.errorProperties(error)
        XCTAssertEqual(props["error_code"] as? Int, 260)
        XCTAssertFalse(props.values.contains { "\($0)".contains("IMG_0001") }, "no description")
        let admitted = UsageEvents.admit(event: "error", properties: props.merging(["feature": "import"]) { a, _ in a })
        XCTAssertEqual(admitted?["error_domain"] as? String, NSCocoaErrorDomain)
    }
}
