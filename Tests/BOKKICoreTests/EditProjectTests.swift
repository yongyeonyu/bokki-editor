import AVFoundation
import XCTest
@testable import BOKKICore

final class EditProjectTests: XCTestCase {
    // 60 fps grid on a 600 timescale: every frame is 10 ticks.
    func t(_ ticks: Int64) -> CMTime { CMTime(value: ticks, timescale: 600) }
    func snap60(_ c: ClipRef, _ time: CMTime) -> CMTime {
        let frame = (time.seconds * 60).rounded()
        return CMTime(value: Int64(frame) * 10, timescale: 600)
    }
    func clip(_ name: String, seconds: Int64 = 10) -> ClipRef {
        ClipRef(assetIdentifier: "ID-\(name)", filename: "\(name).MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                duration: RationalTime(value: seconds * 600, timescale: 600))
    }
    func project(_ clips: ClipRef...) -> EditProject {
        var p = EditProject(name: "test"); clips.forEach { p.addClip($0) }; return p
    }
    func url(_ c: ClipRef) -> URL { URL(fileURLWithPath: "/tmp/\(c.filename)") }

    func testAddClipCreatesOneFullCut() {
        let p = project(clip("a"))
        XCTAssertEqual(p.cuts.count, 1)
        XCTAssertEqual(p.timelineDuration.seconds, 10)
        XCTAssertEqual(p.keptDuration.seconds, 10)
    }

    func testSplitSnapsToFrameAndKeepsTotalLength() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: CMTime(seconds: 3.004, preferredTimescale: 600), snap: snap60)
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertEqual(p.cuts[0].end, RationalTime(value: 1800, timescale: 600))     // 3.0 s, nearest frame
        XCTAssertEqual(p.cuts[1].start, p.cuts[0].end)
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0)
    }

    func testSplitOnBoundaryOrOutsideThrows() throws {
        var p = project(clip("a"))
        XCTAssertThrowsError(try p.split(atTimeline: .zero, snap: snap60))
        XCTAssertThrowsError(try p.split(atTimeline: t(6000), snap: snap60))
        XCTAssertThrowsError(try p.split(atTimeline: t(7000), snap: snap60))
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertThrowsError(try p.split(atTimeline: t(3000), snap: { _, x in x }), "splitting at an existing boundary must fail")
    }

    func testDeleteKeepsCutVisibleButSkipsItInPlaybackAndPlan() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(2400), snap: snap60)   // 4 s
        try p.split(atTimeline: t(4200), snap: snap60)   // 7 s
        try p.setDeleted(true, cutID: p.cuts[1].id)
        XCTAssertEqual(p.cuts.count, 3)
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0, "deleted cut still occupies the timeline")
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(4200)), 0)
        let ranges = p.keptTimelineRanges()
        XCTAssertEqual(ranges.count, 2)
        XCTAssertEqual(CMTimeCompare(ranges[0].end, t(2400)), 0)
        XCTAssertEqual(CMTimeCompare(ranges[1].start, t(4200)), 0)
        // playback landing inside the deleted part jumps to the next kept cut
        XCTAssertEqual(CMTimeCompare(p.playableTime(from: t(3000))!, t(4200)), 0)
        XCTAssertEqual(CMTimeCompare(p.playableTime(from: t(1000))!, t(1000)), 0)
        // export plan has two segments, with the deleted range absent
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.count, 2)
        XCTAssertEqual(plan.segments[0].end, RationalTime(value: 2400, timescale: 600))
        XCTAssertEqual(plan.segments[1].start, RationalTime(value: 4200, timescale: 600))
    }

    func testRestoreBringsBackFullPlan() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        try p.setDeleted(false, cutID: p.cuts[1].id)
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.count, 1, "contiguous kept cuts of one clip merge back into one segment")
        XCTAssertEqual(plan.segments[0].start.seconds, 0)
        XCTAssertEqual(plan.segments[0].end.seconds, 10)
    }

    func testPlanAcrossTwoClipsKeepsOrder() throws {
        let a = clip("a"), b = clip("b", seconds: 4)
        var p = project(a, b)
        try p.split(atTimeline: t(3000), snap: snap60)             // inside clip a at 5 s
        try p.setDeleted(true, cutID: p.cuts[0].id)                  // delete first half of a
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.map(\.source.displayName), ["a.MOV", "b.MOV"])
        XCTAssertEqual(plan.segments[0].start.seconds, 5)
        XCTAssertEqual(plan.totalDuration.seconds, 5 + 4)
    }

    func testTimelineLocationRoundTrip() throws {
        let a = clip("a", seconds: 4), b = clip("b", seconds: 4)
        let p = project(a, b)
        let loc = p.location(atTimeline: t(3000))!        // 5 s => second clip, 1 s in
        XCTAssertEqual(loc.index, 1)
        XCTAssertEqual(CMTimeCompare(loc.sourceTime, t(600)), 0)
        XCTAssertEqual(CMTimeCompare(p.timelineTime(cutIndex: 1, sourceTime: loc.sourceTime), t(3000)), 0)
        XCTAssertEqual(p.location(atTimeline: p.timelineDuration)?.index, 1, "the very end maps to the last cut")
        XCTAssertNil(p.location(atTimeline: t(-1)))
    }

    func testJoinHealsASplit() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        try p.joinWithNext(cutID: p.cuts[0].id)
        XCTAssertEqual(p.cuts.count, 1)
        XCTAssertEqual(p.cuts[0].end.seconds, 10)
        try p.split(atTimeline: t(3000), snap: snap60)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        XCTAssertThrowsError(try p.joinWithNext(cutID: p.cuts[0].id), "cuts in different states must not join")
    }

    func testRemoveClipRemovesItsCuts() throws {
        let a = clip("a"), b = clip("b")
        var p = project(a, b)
        try p.split(atTimeline: t(3000), snap: snap60)
        p.removeClip(a.id)
        XCTAssertEqual(p.clips.count, 1)
        XCTAssertTrue(p.cuts.allSatisfy { $0.clipID == b.id })
    }

    func testNoKeptCutsCannotExport() throws {
        var p = project(clip("a"))
        try p.setDeleted(true, cutID: p.cuts[0].id)
        XCTAssertFalse(p.hasKeptCuts)
        XCTAssertThrowsError(try p.editPlan(sourceURL: url))
        XCTAssertNil(p.playableTime(from: .zero))
    }

    func testJSONRoundTripAndStableShape() throws {
        var p = project(clip("a"), clip("b"))
        try p.split(atTimeline: t(3000), snap: snap60)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        p.playhead = RationalTime(value: 1234, timescale: 600)
        p.lastExport = ExportRecord(assetIdentifier: "NEW-ID", date: Date(timeIntervalSince1970: 1_700_000_000), verified: true)
        let data = try p.jsonData()
        let back = try EditProject.decode(data)
        XCTAssertEqual(back, p)
        // loading and saving again must not change the file
        XCTAssertEqual(try back.jsonData(), data)
        let text = String(decoding: data, as: UTF8.self)
        for key in ["\"version\"", "\"clips\"", "\"cuts\"", "\"isDeleted\"", "\"assetIdentifier\"", "\"lastExport\""] { XCTAssertTrue(text.contains(key), key) }
    }

    func testKeptTimelineMappingSkipsDeletedCuts() throws {
        var p = project(clip("a"))                              // 0..10 s
        try p.split(atTimeline: t(2400), snap: snap60)          // 4 s
        try p.split(atTimeline: t(4200), snap: snap60)          // 7 s
        try p.setDeleted(true, cutID: p.cuts[1].id)             // delete 4..7
        func k(_ ticks: Int64) -> Int64 { p.keptTime(forTimeline: t(ticks)).value }
        XCTAssertEqual(k(1200), 1200)                           // 2 s stays 2 s
        XCTAssertEqual(k(3000), 2400)                           // inside deleted -> start of next kept (4 s kept)
        XCTAssertEqual(k(4200), 2400)                           // 7 s timeline = 4 s kept
        XCTAssertEqual(k(5000), 3200)
        XCTAssertEqual(p.keptTime(forTimeline: t(6000)).value, 4200)
        func tl(_ ticks: Int64) -> Int64 { p.timelineTime(forKept: t(ticks)).value }
        XCTAssertEqual(tl(1200), 1200)
        XCTAssertEqual(tl(2400), 4200)                          // first instant after the gap
        XCTAssertEqual(tl(3200), 5000)
        XCTAssertEqual(p.timelineTime(forKept: t(4200)).value, 6000)
        for ticks in stride(from: Int64(0), through: 2399, by: 10) { XCTAssertEqual(tl(k(ticks)), ticks) }
        for ticks in stride(from: Int64(4200), through: 5990, by: 10) { XCTAssertEqual(tl(k(ticks)), ticks) }
    }

    func testEqualRationalsWithDifferentTimescalesAreEqual() {
        XCTAssertEqual(RationalTime(value: 1, timescale: 2), RationalTime(value: 300, timescale: 600))
        XCTAssertEqual(Set([RationalTime(value: 1, timescale: 2), RationalTime(value: 300, timescale: 600)]).count, 1)
    }

    // MARK: - Saved-file compatibility

    func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
        return try Data(contentsOf: url)
    }

    /// Golden file: a project saved by the first shipped format must keep loading unchanged. When the format
    /// changes, ADD a new fixture and keep this one.
    func testGoldenV1ProjectStillDecodes() throws {
        let p = try EditProject.decode(fixture("project-v1.json"))
        XCTAssertEqual(p.version, 1)
        XCTAssertEqual(p.name, "Oct 16 edit")
        XCTAssertEqual(p.cuts.count, 3)
        XCTAssertEqual(p.cuts.map(\.isDeleted), [false, true, false])
        XCTAssertEqual(p.clips[0].filename, "IMG_2789.MOV")
        XCTAssertNil(p.clips[0].modificationDate, "fields added later are optional")
        XCTAssertEqual(p.playhead, RationalTime(value: 2061, timescale: 600))
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(4121 - (2551 - 1231))), 0)
    }

    func testNewerFormatIsRefusedNotDropped() throws {
        var json = String(decoding: try fixture("project-v1.json"), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 99")
        XCTAssertThrowsError(try EditProject.decode(Data(json.utf8))) { error in
            guard case EditError.newerVersion(let v) = error else { return XCTFail("wrong error \(error)") }
            XCTAssertEqual(v, 99)
        }
    }

    func testFingerprintMatching() {
        var c = clip("a")
        c.modificationDate = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(c.looksLike(creationDate: nil, pixelWidth: 1920, pixelHeight: 1080, duration: 10.2))
        XCTAssertFalse(c.looksLike(creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: 10))
        XCTAssertFalse(c.looksLike(creationDate: nil, pixelWidth: 1920, pixelHeight: 1080, duration: 30))
        XCTAssertFalse(c.isModified(since: Date(timeIntervalSince1970: 1_700_000_000.4)))
        XCTAssertTrue(c.isModified(since: Date(timeIntervalSince1970: 1_700_000_600)))
        XCTAssertFalse(c.isModified(since: nil))
    }

    func testPlanJSONAcceptsOldBareURLSource() throws {
        let json = #"{"segments":[{"source":"file:///tmp/a.MOV","start":{"value":0,"timescale":600},"end":{"value":600,"timescale":600}}]}"#
        let plan = try JSONDecoder().decode(EditPlan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.segments[0].source.url?.path, "/tmp/a.MOV")
        let again = try JSONDecoder().decode(EditPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(again, plan)
    }
}
