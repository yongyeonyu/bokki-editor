import AVFoundation
import XCTest
@testable import BOKKICore

final class ExportPlannerTests: XCTestCase {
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
