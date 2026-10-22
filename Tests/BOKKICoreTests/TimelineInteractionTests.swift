import CoreMedia
import XCTest
@testable import BOKKICore

final class TimelineInteractionTests: XCTestCase {
    func clip(_ name: String, seconds: Int64) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: seconds * 600, timescale: 600))
    }
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    func snap(_ c: ClipRef, _ x: CMTime) -> CMTime { CMTime(value: Int64((x.seconds * 60).rounded()) * 10, timescale: 600) }

    /// Three cuts of 2 s, 3 s and 5 s on a 100 pt/s timeline in a 400 pt wide view, playhead at 0 s.
    func fixture() throws -> (EditProject, TimelineGeometry, UUID, UUID, UUID) {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 10))
        try p.split(atTimeline: t(2), snap: snap)
        try p.split(atTimeline: t(5), snap: snap)
        return (p, TimelineGeometry(pointsPerSecond: 100, viewportWidth: 400, playhead: 0), p.cuts[0].id, p.cuts[1].id, p.cuts[2].id)
    }

    func testGeometryRoundTrip() {
        let g = TimelineGeometry(pointsPerSecond: 80, viewportWidth: 360, playhead: 3)
        XCTAssertEqual(g.x(forSeconds: 3), 180, accuracy: 1e-9)
        XCTAssertEqual(g.seconds(forX: g.x(forSeconds: 7.25)), 7.25, accuracy: 1e-9)
        XCTAssertEqual(TimelineGeometry.fit(width: 300, duration: 10), 30, accuracy: 1e-9)
        XCTAssertEqual(TimelineGeometry.fit(width: 300, duration: 1000), 8, "never below the minimum zoom")
    }

    /// A dissolve pulls the cut after it back over the end of the cut before: the last cut's touch span must start
    /// where it is drawn, or its trim handles sit a dissolve-length to the right and cannot be grabbed.
    /// The one-pass starts equal the one-at-a-time starts, with dissolves, deleted cuts and a sped-up cut in the mix.
    func testTimelineStartsMatchTheOneAtATimeStarts() throws {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 10))
        p.addClip(clip("b", seconds: 10))
        p.addClip(clip("c", seconds: 10))
        try p.setTransition(1, afterCutID: p.cuts[0].id)
        try p.setSpeed(2, cutID: p.cuts[1].id)
        try p.setTransition(0.5, afterCutID: p.cuts[1].id)
        let starts = p.timelineStarts()
        for i in p.cuts.indices {
            XCTAssertEqual(starts[i].seconds, p.timelineStart(ofCutAt: i).seconds, accuracy: 1e-9, "cut \(i)")
        }
    }

    func testCutSpansFollowADissolveOverlap() throws {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 10))
        p.addClip(clip("b", seconds: 10))
        try p.setTransition(1, afterCutID: p.cuts[0].id)
        let g = TimelineGeometry(pointsPerSecond: 100, viewportWidth: 400, playhead: 0)
        let spans = p.cutSpans(g)
        let drawnStart = g.x(forSeconds: p.timelineStart(ofCutAt: 1).seconds)
        XCTAssertEqual(spans[1].lowerBound, drawnStart, accuracy: 1e-6, "the last cut starts where the dissolve puts it")
        XCTAssertEqual(spans[1].upperBound, g.x(forSeconds: p.timelineDuration.seconds), accuracy: 1e-6, "and ends at the timeline's end")
        XCTAssertEqual(p.hitTest(x: drawnStart + 2, geometry: g, selected: p.cuts[1].id), .handle(cutIndex: 1, edge: .start))
    }

    func testCutSpansTileTheTimelineAroundThePlayhead() throws {
        let (p, g, _, _, _) = try fixture()
        let spans = p.cutSpans(g)
        XCTAssertEqual(spans[0].lowerBound, 200, accuracy: 1e-6)      // playhead (0 s) is at x = 200
        XCTAssertEqual(spans[0].upperBound, 400, accuracy: 1e-6)
        XCTAssertEqual(spans[1].lowerBound, spans[0].upperBound, accuracy: 1e-6)
        XCTAssertEqual(spans[2].upperBound, 200 + 1000, accuracy: 1e-6)
    }

    /// A cut that ends before it starts used to make `cutSpans` build an invalid range and crash on the first touch.
    func testDamagedCutDoesNotCrashTheTimelineAndIsDroppedOnLoad() throws {
        var (p, g, _, _, _) = try fixture()
        p.cuts[1].end = RationalTime(value: p.cuts[1].start.value - 600, timescale: p.cuts[1].start.timescale)
        XCTAssertEqual(p.cutSpans(g).count, 3, "no trap: the damaged cut counts as empty")
        _ = p.hitTest(x: 250, geometry: g, selected: nil)
        let loaded = try EditProject.decode(try p.jsonData())
        XCTAssertEqual(loaded.cuts.count, 2, "the damaged cut is dropped when the file is opened")
        let nan = TimelineGeometry(pointsPerSecond: .nan, viewportWidth: 400, playhead: 0)
        XCTAssertEqual(loaded.cutSpans(nan).count, 2, "a non-finite zoom does not trap either")
    }

    func testHitTestPrefersHandlesOfTheSelectedCut() throws {
        let (p, g, first, second, _) = try fixture()
        XCTAssertEqual(p.hitTest(x: 300, geometry: g, selected: nil), .cut(0))
        XCTAssertEqual(p.hitTest(x: 500, geometry: g, selected: nil), .cut(1))
        XCTAssertEqual(p.hitTest(x: 100, geometry: g, selected: nil), .none)
        // selected cut 0 spans 200...400: grab handles near both edges
        XCTAssertEqual(p.hitTest(x: 206, geometry: g, selected: first), .handle(cutIndex: 0, edge: .start))
        XCTAssertEqual(p.hitTest(x: 395, geometry: g, selected: first), .handle(cutIndex: 0, edge: .end))
        XCTAssertEqual(p.hitTest(x: 300, geometry: g, selected: first), .cut(0))
        // at the shared boundary the SELECTED cut's handle wins over the neighbour's body
        XCTAssertEqual(p.hitTest(x: 405, geometry: g, selected: second), .handle(cutIndex: 1, edge: .start))
        XCTAssertEqual(p.hitTest(x: 395, geometry: g, selected: second), .handle(cutIndex: 1, edge: .start))
    }

    func testHandleRadiusShrinksOnVeryShortCuts() throws {
        var p = EditProject(name: "t"); p.addClip(clip("a", seconds: 10))
        try p.split(atTimeline: CMTime(value: 30, timescale: 600), snap: snap)        // first cut 0.05 s = 5 pt wide
        let g = TimelineGeometry(pointsPerSecond: 100, viewportWidth: 400, playhead: 0)
        let first = p.cuts[0].id
        XCTAssertEqual(p.hitTest(x: 200, geometry: g, selected: first), .handle(cutIndex: 0, edge: .start))
        XCTAssertEqual(p.hitTest(x: 205, geometry: g, selected: first), .handle(cutIndex: 0, edge: .end), "both handles stay reachable")
    }

    func testReorderDestinationUsesCutCentres() throws {
        let (p, g, _, _, _) = try fixture()          // centres at x = 300, 550, 950 (cut 0 is being dragged: others at 550, 950)
        XCTAssertEqual(p.reorderDestination(draggingIndex: 0, x: 100, geometry: g), 0)
        XCTAssertEqual(p.reorderDestination(draggingIndex: 0, x: 700, geometry: g), 1)
        XCTAssertEqual(p.reorderDestination(draggingIndex: 0, x: 2000, geometry: g), 2)
        XCTAssertEqual(p.reorderDestination(draggingIndex: 2, x: 100, geometry: g), 0)
    }

    func testTouchOnEmptyAreaOrBodyStartsAScrubThatFollowsTheFinger() throws {
        let (p, g, _, _, _) = try fixture()
        var i = TimelineInteraction()
        i.begin(x: 300, geometry: g, project: p, selected: nil)
        XCTAssertEqual(i.mode, .scrub(originPlayhead: 0))
        XCTAssertFalse(i.update(x: 303), "below the drag threshold")
        XCTAssertTrue(i.update(x: 320), "first movement beyond the threshold")
        XCTAssertFalse(i.update(x: 340), "only the first one reports")
        // dragging the film 100 pt to the left moves the playhead 1 s forward
        XCTAssertEqual(i.scrubbedPlayhead(x: 200, pointsPerSecond: 100)!, 1.0, accuracy: 1e-9)
        XCTAssertNil(i.trimmedSource(x: 200, pointsPerSecond: 100))
    }

    func testTouchOnAHandleTrimsOnlyAfterItIsHeld() throws {
        let (p, g, first, _, _) = try fixture()
        var i = TimelineInteraction()
        i.begin(x: 396, geometry: g, project: p, selected: first)          // end handle of cut 0 (source end = 2 s)
        // a touch that is not held yet scrubs, so a quick move cannot trim by accident
        XCTAssertEqual(i.mode, .scrub(originPlayhead: 0))
        XCTAssertTrue(i.longPress())
        XCTAssertEqual(i.mode, .trim(cutIndex: 0, edge: .end, originSource: 2))
        i.update(x: 450)
        XCTAssertEqual(i.trimmedSource(x: 446, pointsPerSecond: 100)!, 2.5, accuracy: 1e-9)
        XCTAssertNil(i.scrubbedPlayhead(x: 446, pointsPerSecond: 100))
    }

    func testAHandleMovedBeforeTheHoldScrubs() throws {
        let (p, g, first, _, _) = try fixture()
        var i = TimelineInteraction()
        i.begin(x: 396, geometry: g, project: p, selected: first)
        i.update(x: 450)                                                 // moved before the hold: no longPress
        XCTAssertFalse(i.longPress())
        XCTAssertEqual(i.mode, .scrub(originPlayhead: 0))
    }

    func testLongPressOnACutStartsReorderOnlyIfTheFingerHasNotMoved() throws {
        let (p, g, _, _, _) = try fixture()
        var held = TimelineInteraction()
        held.begin(x: 500, geometry: g, project: p, selected: nil)
        XCTAssertTrue(held.longPress())
        XCTAssertEqual(held.mode, .reorder(cutIndex: 1))
        XCTAssertFalse(held.isTap)

        var dragged = TimelineInteraction()
        dragged.begin(x: 500, geometry: g, project: p, selected: nil)
        dragged.update(x: 540)
        XCTAssertFalse(dragged.longPress(), "already scrubbing")

        var empty = TimelineInteraction()
        empty.begin(x: 50, geometry: g, project: p, selected: nil)
        XCTAssertFalse(empty.longPress(), "nothing under the finger")
    }

    func testTapIsATouchThatNeverMoved() throws {
        let (p, g, _, _, _) = try fixture()
        var i = TimelineInteraction()
        i.begin(x: 300, geometry: g, project: p, selected: nil)
        i.update(x: 302)
        XCTAssertTrue(i.isTap)
        i.end()
        XCTAssertEqual(i.mode, .idle)
        XCTAssertFalse(i.isTap)
    }
}
