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

    func testReorderedSourcesAreNotSplicedButReported() {
        let r = resolve(1500, 2700, reordering: true)
        XCTAssertNil(r.head)
        XCTAssertEqual(r.copy, CMTimeRange(start: t(1500), end: t(2700)))
        XCTAssertTrue(r.privacyUnavailable)
        XCTAssertFalse(resolve(1200, 2400, reordering: true).privacyUnavailable, "a keyframe start needs no privacy cut")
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
        XCTAssertFalse(QualityVerifier.passes(.init(frames: 10, averagePSNR: 44, minimumPSNR: 44)))
        XCTAssertFalse(QualityVerifier.passes(.init(frames: 10, averagePSNR: 50, minimumPSNR: 39)))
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
}
