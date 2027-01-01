"""Instrument a disposable QA app copy. Run GuideUITests/testReviewFixes after building."""
from pathlib import Path
import sys

here = Path(__file__).resolve().parent
source = here.parents[1] / "App"
target = Path(sys.argv[1]).resolve()
paths = ["Sources/BOKKIApp.swift", "UITests/GuideUITests.swift", "Sources/Screens/PreviewPicture.swift",
         "Sources/Editor/EditorModel+Debug.swift", "Sources/Screens/EditorView.swift",
         "Sources/Editor/EditorModel.swift"]
if source.resolve() == target or any((target / name).samefile(source / name) for name in paths):
    raise SystemExit("Use a separate copy of App")
if "com.bokki.editor.framechecks" not in (target / "BOKKI.xcodeproj/project.pbxproj").read_text():
    raise SystemExit("Requires the isolated framechecks bundle ID")


def insert(path, anchor, addition):
    text = path.read_text()
    if text.count(anchor) != 1 or addition in text:
        raise SystemExit(f"Unexpected source in {path}")
    path.write_text(text.replace(anchor, addition + anchor))


insert(target / paths[0], '    @State private var settings', '    @State private var rateStatus = "Preparing"\n')
insert(target / paths[0], 'if CommandLine.arguments.contains("-spike") {',
       'if CommandLine.arguments.contains("-rate-probe") { Text(rateStatus).accessibilityIdentifier("rateResult").task { rateStatus = await runRateProbe() } } else '
       'if CommandLine.arguments.contains("-review-test") { Text(reviewChecks()).accessibilityIdentifier("reviewResult") } else ')
insert(target / paths[1], '    private func launch(open:', '''    func testNumberedExports() {
        for container in ["-mov", "-mp4"] {
            app.launchArguments = ["-ui-test", "-lang", "en", "-rate-probe", container]
            app.launch()
            let report = app.staticTexts["rateResult"]
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'RATEQA'"), object: report)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 300), .completed)
            let status = report.label
            print(status)
            XCTAssertFalse(status.contains("INVALID"))
            XCTAssertTrue(status.contains("pass 120fps") && status.contains("pass 240fps"))
            app.terminate()
        }
    }

    func testReviewFixes() {
        app.launchArguments = ["-ui-test", "-review-test"]
        app.launch()
        let status = app.staticTexts["reviewResult"]
        XCTAssertTrue(status.waitForExistence(timeout: 30))
        print("REVIEW5 " + status.label)
        XCTAssertEqual(status.label, "pass")
    }

''')
with (target / paths[2]).open("a") as output:
    output.write("\n" + (here / "ReviewChecks.swift").read_text())

insert(target / paths[3], '        _ = touchLogVersion\n        _ = timelapseReady',
       '        if CommandLine.arguments.contains("-cut-probe") { return lastSaid }\n')
with (target / paths[3]).open("a") as output:
    output.write("\n" + (here / "Performance.swift").read_text())
    output.write("\n" + (here / "HighRate.swift").read_text())

if "--scrub-comparison" in sys.argv[2:]:
    insert(target / paths[5], '    private func nearestSnap(to seconds: Double) -> Double? {',
           '    private let qaLinear = CommandLine.arguments.contains("-linear-scrub")\n')
    insert(target / paths[5], '        if let cachedBaseDuration',
           '        if qaLinear { return snapshot.timelineDuration }\n')
    insert(target / paths[5], '        if cachedScrubIndex == nil',
           '        if qaLinear { return project.snapPoints().min { abs($0 - seconds) < abs($1 - seconds) } }\n')
    insert(target / paths[5], '        let ranges = keptRanges\n        var lo',
           '        if qaLinear { return project.playableTime(from: time) }\n')

insert(target / paths[4], '                lesson = 1\n',
       '                if CommandLine.arguments.contains("-cut-probe") { Task { await model.runCutProbe() }; return }\n')
insert(target / paths[1], '    private func launch(open:', '''    func testTimelineFootprint() throws {
        app.launchArguments = ["-ui-test", "-lang", "en", "-cut-probe"]
        app.launch()
        let sample = app.buttons["trySamples"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 90))
        sample.tap()
        let probe = app.descendants(matching: .any)["cutlist"].firstMatch
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format:"label BEGINSWITH 'CUTPROBE' OR label BEGINSWITH 'INVALID'"), object:probe)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 240), .completed)
        let result = probe.label
        print(result)
        XCTAssertFalse(result.contains("INVALID"))
        XCTAssertEqual(result.components(separatedBy:"MiB=").count, 10)
    }

''')

# A direct launch avoids relying on XCTest's system automation service.
insert(target / paths[4], '                    .animation(.easeInOut(duration: 0.2), value: model.toast)\n            } else {\n                topBar', '''                    .task {
                        guard CommandLine.arguments.contains("-direct-probe") else { return }
                        try? await Task.sleep(for: .seconds(1))
                        if !Task.isCancelled { trySamples() }
                    }
''')

# Optional within-build comparison. Only the isolated copy may take the old path.
if "--compare" in sys.argv[2:]:
    p = target / paths[5]
    s=p.read_text().replace('    var timelineMapping: TimelineMapping {','    let qaOriginal = CommandLine.arguments.contains("-original-path")\n    var timelineMapping: TimelineMapping {\n        if qaOriginal { return project.timelineMapping(compressDeleted: !showDeletedCuts) }')
    s=s.replace('        if let cachedStarts {','        if qaOriginal { return snapshot.timelineStarts() }\n        if let cachedStarts {')
    s=s.replace('let stable = previewProject == nil','let stable = !qaOriginal && previewProject == nil')
    s=s.replace('let reuseFull = rebuild &&','let reuseFull = !qaOriginal && rebuild &&')
    s=s.replace('keptItem = canSharePreview ? fullItem : makeItem','keptItem = !qaOriginal && canSharePreview ? fullItem : makeItem')
    s=s.replace('where project.cuts[index].transitionOut != nil && project.canDissolve','where (qaOriginal || project.cuts[index].transitionOut != nil) && project.canDissolve')
    s=s.replace('let out = cut.transitionOut != nil && project.canDissolve','let out = (qaOriginal || cut.transitionOut != nil) && project.canDissolve')
    s=s.replace('if cut.transitionOut != nil, project.canDissolve','if qaOriginal || cut.transitionOut != nil, project.canDissolve')
    p.write_text(s)
