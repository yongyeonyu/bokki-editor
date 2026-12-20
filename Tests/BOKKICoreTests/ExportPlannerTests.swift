import AVFoundation
import XCTest
@testable import BOKKICore

final class ExportPlannerTests: XCTestCase {
    func testEditIndexMatchesFirstContainingEditAcrossGapsAndRepeats() {
        func tick(_ value: Int) -> CMTime { CMTime(value: Int64(value), timescale: 600) }
        func edit(_ start: Int, _ output: Int) -> CMTimeMapping {
            CMTimeMapping(source: CMTimeRange(start: tick(start), duration: tick(5)),
                          target: CMTimeRange(start: tick(output), duration: tick(5)))
        }
        let ordered = (0..<100).map { edit($0 * 7, $0 * 5) }
        for list in [ordered, [edit(3, 70), edit(1, 0), edit(3, 50)], [edit(0, 5), edit(5, 10)], []] {
            let index = MediaEditIndex(list)
            for n in -1...701 {
                let t = tick(n)
                let expected = list.first { $0.source.containsTime(t) }.map { $0.target.start + (t - $0.source.start) }
                XCTAssertEqual(index.movieTime(t), expected)
            }
        }
    }

    func testCameraLookRecipeOnlySurvivesUnchangedPictures() async throws {
        let item = AVMutableMetadataItem()
        item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + BokkiCapture.capture)
        item.value = #"{"lutIdentifier":"shotguide-porto_film","lutIntensity":"0.8","lutRecipeVersion":"1","lutScope":"full_frame","lutApplied":"0"}"# as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        let kept = await BokkiCapture.movieMetadata([item], plan: plan(0, 600))
        let before = await BokkiCapture.read(kept)
        XCTAssertEqual(before.lookApplied, false)
        let changed = await BokkiCapture.movieMetadata([item], plan: plan(0, 600), pictureRendered: true)
        let after = await BokkiCapture.read(changed)
        XCTAssertNil(after.lookApplied)
        XCTAssertEqual(after.lookPercent, before.lookPercent)
        let value = try await changed.first?.load(.stringValue)
        XCTAssertFalse(try XCTUnwrap(value).contains("lutApplied"))
        XCTAssertFalse(try XCTUnwrap(value).contains("lutRecipeVersion"))
    }

    func testBokkiMetadataIsIndependentAndNeverLabelsAMontage() async {
        func item(_ key: String, _ text: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + key)
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.value = text as NSString
            return item
        }
        let cam = item(BokkiCapture.capture, #"{"lutIdentifier":"shotguide-porto_film","lutIntensity":"0.8"}"#)
        let ref = item(BokkiCapture.reference, #"{"version":1,"matrix":[1,0,0,0,1,0,0,0,1],"appliedToPixels":false}"#)
        let first = await BokkiCapture.read([cam, ref])
        XCTAssertTrue(first.fromCamera)
        XCTAssertEqual(first.lookPercent, 80)
        XCTAssertEqual(first.calibrationApplied, false)
        XCTAssertFalse(first.qrProcessed)
        let software = item("com.apple.quicktime.software", "BOKKI CAM 1.0")
        let other = item("com.apple.quicktime.title", "Test")
        let items = [cam, ref, software, item(BokkiCapture.processed, "1"), other]
        var p = plan(0, 600)
        p.segments.append(plan(1200, 1800).segments[0])
        let preserved = await BokkiCapture.movieMetadata(items, plan: p)
        let result = await BokkiCapture.read(preserved)
        XCTAssertTrue(result.qrProcessed)
        XCTAssertEqual(result.calibrationApplied, false)
        XCTAssertEqual(preserved.count, items.count)
        p.segments[1].source = SourceRef(id: "other")
        let mixed = await BokkiCapture.movieMetadata(items, plan: p)
        XCTAssertEqual(mixed.map(\.identifier), [other.identifier])
        let invalid = await BokkiCapture.read([item(BokkiCapture.reference, "{}"), item(BokkiCapture.processed, "true")])
        XCTAssertFalse(invalid.recognized)
    }

    func t(_ ticks: Int64) -> CMTime { CMTime(value: ticks, timescale: 600) }
    let source = SourceRef(id: "a")

    // 60 fps (10 ticks per frame), a key frame every 60 frames (600 ticks), 3000 ticks long.
    func grid(reordering: Bool = false) -> FrameGrid {
        let times = stride(from: Int64(0), to: 3000, by: 10).map { CMTime(value: $0, timescale: 600) }
        let sync = stride(from: Int64(0), to: 3000, by: 600).map { CMTime(value: $0, timescale: 600) }
        return FrameGrid(times: times, syncTimes: sync, hasReordering: reordering, end: t(3000))
    }

    func plan(_ start: Int64, _ end: Int64) -> EditPlan {
        EditPlan(segments: [CutSegment(source: source, start: RationalTime(t(start)), end: RationalTime(t(end)))])
    }

    func resolve(_ start: Int64, _ end: Int64, privacy: Bool = true, reordering: Bool = false) -> ResolvedSegment {
        ExportPlanner.resolve(plan: plan(start, end), grids: [source: grid(reordering: reordering)], options: ExportOptions(privacyCut: privacy))[0]
    }

    func testStartOnKeyFrameIsPureCopy() {
        let r = resolve(1200, 2400)
        XCTAssertNil(r.head)
        XCTAssertEqual(r.copy, CMTimeRange(start: t(1200), end: t(2400)))
        XCTAssertFalse(r.privacyUnavailable)
    }

    func testIndexedQueriesMatchLinearSearchIncludingRepeatedTimes() {
        let times = [0, 10, 20, 20, 30, 40, 50, 60, 70].map { t(Int64($0)) }
        let sync = [t(0), t(30), t(60)]
        let ends = [t(0), t(10), t(20), t(20), t(50), t(70)]
        let grid = FrameGrid(times: times, syncTimes: sync, cleanEndTimes: ends, hasReordering: true, end: t(80))
        for tick in stride(from: Int64(-5), through: 90, by: 5) {
            let point = CMTime(value: tick * 2, timescale: 1200)
            XCTAssertEqual(grid.containsFrame(at: point), times.contains(point))
            XCTAssertEqual(grid.ceil(point), times.first { $0 >= point } ?? grid.end)
            XCTAssertEqual(grid.floor(point), times.last { $0 <= point } ?? times[0])
            XCTAssertEqual(grid.cleanSync(atOrAfter: point), sync.first { $0 >= point })
            XCTAssertEqual(grid.isCleanEnd(point), point > t(70) || ends.contains(point))
            for start in stride(from: Int64(-5), through: tick, by: 5) {
                let range = CMTimeRange(start: t(start), end: point)
                XCTAssertEqual(Array(grid.frameTimes(in: range)), times.filter { range.containsTime($0) })
                XCTAssertEqual(grid.cleanEnd(atOrBefore: point, after: t(start)), ends.last { $0 <= point && $0 > t(start) })
            }
        }
        XCTAssertTrue(grid.frameTimes(in: .invalid).isEmpty)
        XCTAssertThrowsError(try CutExporter.requireFrameAligned(plan(15, 50), grids: [source: grid]))
        XCTAssertNoThrow(try CutExporter.requireFrameAligned(plan(20, 80), grids: [source: grid]))
    }

    func testPreviewReusesOnlyMatchingSourceAndReadsMissingGrid() async throws {
        // No file for the first source. The preview can only succeed by reusing its grid.
        var p = plan(600, 1200)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips/camera-bframes-2997.mov")
        let other = SourceRef(id: source.id, url: url)
        let end = CMTime(value: 30_030, timescale: 30_000)
        p.segments.append(CutSegment(source: other, start: RationalTime(.zero), end: RationalTime(end)))
        let partial = [source: grid()]
        let complete = [source: grid(), other: try await FrameGrid.load(url)]
        let result = try await CutExporter.preview(plan: p, grids: partial)
        let expected = try await CutExporter.preview(plan: p, grids: complete)
        XCTAssertTrue(result.isFullyLossless)
        XCTAssertEqual(result.copiedSeconds, 2.001, accuracy: 1e-8)
        XCTAssertEqual(result.copiedSeconds, expected.copiedSeconds)
        let kinds = try await CutExporter.segmentKinds(plan: p, grids: partial)
        XCTAssertEqual(kinds, [.exact, .exact])
        // A known grid for the same ID but a different file cannot substitute for the missing original.
        do {
            _ = try await CutExporter.preview(plan: p, grids: [other: grid()])
            XCTFail("Preview accepted a different source URL")
        } catch is CoreError {}
    }

    func testStartAtTheBeginningIsPureCopy() {
        XCTAssertNil(resolve(0, 900).head)
    }

    func testMidGOPStartSplitsIntoReencodedHeadAndCopiedTail() {
        let r = resolve(1500, 2700)               // key frames at 1200 and 1800
        XCTAssertEqual(r.head, CMTimeRange(start: t(1500), end: t(1800)))
        XCTAssertEqual(r.copy, CMTimeRange(start: t(1800), end: t(2700)))
        XCTAssertEqual(CMTimeCompare(r.headDuration, t(300)), 0)
    }

    func testCutInsideOneGOPIsEntirelyReencoded() {
        let r = resolve(1300, 1700)
        XCTAssertEqual(r.head, CMTimeRange(start: t(1300), end: t(1700)))
        XCTAssertNil(r.copy)
    }

    func testCutEndingExactlyAtTheNextKeyFrameIsEntirelyHead() {
        let r = resolve(1500, 1800)
        XCTAssertEqual(r.head, CMTimeRange(start: t(1500), end: t(1800)))
        XCTAssertNil(r.copy)
    }

    func testLastGOPWithoutALaterKeyFrameIsEntirelyHead() {
        let r = resolve(2500, 3000)               // no key frame after 2400
        XCTAssertEqual(r.head, CMTimeRange(start: t(2500), end: t(3000)))
        XCTAssertNil(r.copy)
    }

    func testPrivacyCutOffAlwaysCopies() {
        let r = resolve(1500, 2700, privacy: false)
        XCTAssertNil(r.head)
        XCTAssertEqual(r.copy, CMTimeRange(start: t(1500), end: t(2700)))
    }

    func testReorderedSourcesSpliceAtCleanKeyFrames() {
        // B-frame source with clean key frames: the head is re-encoded up to the next clean key frame, the copy starts there
        let r = resolve(1500, 2700, reordering: true)
        XCTAssertEqual(r.head, CMTimeRange(start: t(1500), end: t(1800)))
        XCTAssertEqual(r.copy, CMTimeRange(start: t(1800), end: t(2700)))
        XCTAssertFalse(r.privacyUnavailable)
        XCTAssertFalse(resolve(1200, 2400, reordering: true).privacyUnavailable, "a keyframe start needs no privacy cut")
    }

    func testOpenGOPKeyFrameIsNotACopyStart() {
        // the key frame at 1800 has leading pictures (displayed before it, decoded after it): a copy from it would pull
        // them in as hidden frames, so the cut re-encodes up to the next clean key frame instead
        var g = grid(reordering: true)
        g = FrameGrid(times: g.times, syncTimes: g.syncTimes, cleanSyncTimes: g.syncTimes.filter { CMTimeCompare($0, t(1800)) != 0 },
                      hasReordering: true, end: g.end)
        let r = ExportPlanner.resolve(plan: plan(1800, 2700), grids: [source: g], options: ExportOptions(privacyCut: true))[0]
        XCTAssertNotNil(r.head, "an open-GOP key frame at the cut is re-encoded, not copied")
        XCTAssertEqual(r.copy, CMTimeRange(start: t(2400), end: t(2700)))
    }

    func testReorderedSourceWithoutCleanKeyFrameIsReported() {
        var g = grid(reordering: true)
        g = FrameGrid(times: g.times, syncTimes: g.syncTimes, cleanSyncTimes: [], hasReordering: true, end: g.end)
        let r = ExportPlanner.resolve(plan: plan(1500, 2700), grids: [source: g], options: ExportOptions(privacyCut: true))[0]
        XCTAssertNil(r.head)
        XCTAssertTrue(r.privacyUnavailable)

        var options = ExportOptions(privacyCut: true)
        options.requireCleanCuts = true
        let safe = ExportPlanner.resolve(plan: plan(1500, 2700), grids: [source: g], options: options)[0]
        XCTAssertTrue(safe.renderAll)
        XCTAssertNil(safe.copy)
        XCTAssertFalse(safe.privacyUnavailable)
    }

    func testMultipleSegmentsAreResolvedIndependently() {
        let p = EditPlan(segments: [
            CutSegment(source: source, start: RationalTime(t(0)), end: RationalTime(t(900))),
            CutSegment(source: source, start: RationalTime(t(1500)), end: RationalTime(t(2700))),
        ])
        let resolved = ExportPlanner.resolve(plan: p, grids: [source: grid()], options: ExportOptions())
        XCTAssertNil(resolved[0].head)
        XCTAssertNotNil(resolved[1].head)
    }

    func testQualityFloorDecision() {
        XCTAssertTrue(QualityVerifier.passes(.init(frames: 10, averagePSNR: 50, minimumPSNR: 45)))
        XCTAssertFalse(QualityVerifier.passes(.init(frames: 10, averagePSNR: 41, minimumPSNR: 41)))
        XCTAssertFalse(QualityVerifier.passes(.init(frames: 10, averagePSNR: 50, minimumPSNR: 37)))
    }

    func testSpeedUpKeepsAboutOneFramePerSpeed() {
        let kept = (0..<10).map { Renderer.keptIndex($0, speed: 2) }
        XCTAssertEqual(kept, [0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
        XCTAssertEqual((0..<5).map { Renderer.keptIndex($0, speed: 0.5) }, [0, 1, 2, 3, 4])   // slowing down keeps every frame
    }

    func testRetimedAndVolumeSegmentsAreRendered() {
        let p = EditPlan(segments: [
            CutSegment(source: source, start: RationalTime(t(0)), end: RationalTime(t(900)), speed: 2),
            CutSegment(source: source, start: RationalTime(t(1200)), end: RationalTime(t(2100)), volume: 0.5),
        ])
        let resolved = ExportPlanner.resolve(plan: p, grids: [source: grid()], options: ExportOptions())
        XCTAssertTrue(resolved[0].renderAll)
        XCTAssertFalse(resolved[1].renderAll)
        XCTAssertTrue(resolved[1].renderAudio)
    }

    func testAFewDroppedFramesDoNotMakeAClipVariableRate() {
        // 60 fps, 10 s, with two dropped frames (two intervals twice as long): an ordinary camera clip
        var times: [CMTime] = []
        var k = 0
        for i in 0..<600 where i != 200 && i != 400 { times.append(CMTime(value: CMTimeValue(i * 10), timescale: 600)); k += 1 }
        let ordinary = FrameGrid(times: times, syncTimes: [times[0]], hasReordering: false, end: CMTime(value: 6000, timescale: 600))
        XCTAssertFalse(ordinary.isVariableRate, "a couple of dropped frames keep the frame rate")
        // slow motion flattened to 30 fps with a 2 s stretch at 1/240 s spacing: variable-rate
        var slow: [CMTime] = []
        var t = 0.0
        while t < 4 { slow.append(CMTime(seconds: t, preferredTimescale: 2400)); t += 1.0 / 30 }
        while t < 6 { slow.append(CMTime(seconds: t, preferredTimescale: 2400)); t += 1.0 / 240 }
        while t < 10 { slow.append(CMTime(seconds: t, preferredTimescale: 2400)); t += 1.0 / 30 }
        let retimed = FrameGrid(times: slow, syncTimes: [slow[0]], hasReordering: false, end: CMTime(value: 24000, timescale: 2400))
        XCTAssertTrue(retimed.isVariableRate, "a retimed stretch makes the clip variable-rate")
    }
}
