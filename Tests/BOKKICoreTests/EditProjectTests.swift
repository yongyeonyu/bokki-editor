import AVFoundation
import XCTest
@testable import BOKKICore

final class EditProjectTests: XCTestCase {
    func testToneCurvePointsAndClamp() {
        XCTAssertEqual((0...4).map { LookGrader.toneValue(at: $0, adjustments: [:]) }, [0, 0.25, 0.5, 0.75, 1])
        let values = ["curve": 1.0, "tone1": -0.1, "tone2": 0.125, "tone3": 0.1]
        XCTAssertEqual(LookGrader.toneValue(at: 1, adjustments: values), 0)
        XCTAssertEqual(LookGrader.toneValue(at: 2, adjustments: values), 0.625)
        XCTAssertEqual(LookGrader.toneValue(at: 3, adjustments: values), 1)
    }

    func testSubtitleShadowRoundTripAndRenderedAlpha() throws {
        let classic = try JSONDecoder().decode(SubtitleStyle.self, from: Data("{}".utf8))
        XCTAssertEqual(classic.shadow, 0)
        let style = SubtitleStyle(background: false, outline: 0.06, shadow: 0.9)
        XCTAssertEqual(try JSONDecoder().decode(SubtitleStyle.self, from: JSONEncoder().encode(style)), style)
        func alpha(_ style: SubtitleStyle) throws -> Int {
            let image = try XCTUnwrap(SubtitleBurn.image(text: "ABC", style: style, size: CGSize(width: 640, height: 480)))
            let data = try XCTUnwrap(image.dataProvider?.data)
            let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
            return stride(from: 3, to: CFDataGetLength(data), by: 4).reduce(0) { $0 + Int(bytes[$1]) }
        }
        var plain = style
        plain.shadow = 0
        XCTAssertGreaterThan(try alpha(style), try alpha(plain))
    }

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

    func testRecoveryRejectsAmbiguousOrMissingSourcesAtomically() throws {
        var p = project(clip("first"), clip("second"))
        for i in p.cuts.indices { p.cuts[i].isDeleted = true }
        let ids = Set(p.cuts.map(\.id))
        let id = p.cuts[0].id
        var broken = p
        broken.cuts[1].id = id
        let duplicate = broken
        XCTAssertThrowsError(try broken.restoreScenes(ids))
        XCTAssertThrowsError(try broken.restoreScene(id))
        XCTAssertEqual(broken, duplicate)
        p.cuts[0].clipID = UUID()
        let missing = p
        XCTAssertThrowsError(try p.restoreScenes(ids))
        XCTAssertThrowsError(try p.restoreScene(id))
        XCTAssertEqual(p, missing)
    }

    func testFramingAndSpeedSurviveSingleFrameRestore() throws {
        var p = project(clip("source"), clip("next"))
        let id = p.cuts[0].id
        let move = ClipAdjust(angle: 24, zoom: 1.5, offsetX: 0.2)
        p.setFrame(cutID: id, adjust: move, fill: true)
        p.cuts[0].speed = 2
        p.cuts[0].fadeIn = 0.2
        p.cuts[0].fadeOut = 0.3
        p.cuts[0].transitionOut = 0.2
        try p.setDeleted(true, cutID: id)
        let range = CMTimeRange(start: t(600), duration: t(10))
        var curve = p
        curve.cuts[0].speedCurve = SpeedCurvePreset.hero.points
        let before = curve
        XCTAssertThrowsError(try curve.restoreScene(id, in: range))
        XCTAssertEqual(curve, before)
        try p.restoreScene(id, in: range)
        let saved = try EditProject.decode(p.jsonData())
        XCTAssertEqual(saved.cuts.map(\.isDeleted), [true, false, true, false])
        XCTAssertEqual(saved.cuts[1].id, id)
        XCTAssertEqual(saved.cuts[1].timelineDuration, t(5))
        XCTAssertEqual(saved.cuts.map(\.fadeIn), [0.2, 0, 0, 0])
        XCTAssertEqual(saved.cuts.map(\.fadeOut), [0, 0, 0.3, 0])
        XCTAssertEqual(saved.cuts.map(\.transitionOut), [nil, nil, 0.2, nil])
        XCTAssertTrue(saved.cuts.prefix(3).allSatisfy { saved.pictureAdjust(for: $0) == move && saved.pictureFill(for: $0) == true })
    }

    func testPerCutFramingAndExplicitScopes() throws {
        let a = clip("a"), b = clip("b")
        var p = project(a, b)
        let legacy = ClipAdjust(quarterTurns: 1)
        p.setClipAdjust(clipID: a.id, adjust: legacy)
        p.setClipFill(clipID: a.id, fill: true)
        let pair = try p.split(atTimeline: t(3000), snap: snap60)
        p.setFrame(cutID: pair.right, adjust: ClipAdjust(), fill: false)
        p = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(p))
        XCTAssertFalse(p.canJoin(boundary: 0))
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.count, 3)
        XCTAssertEqual(plan.segments.map { $0.source.adjust }, [legacy, nil, nil])
        XCTAssertEqual(plan.segments.map { $0.source.fill }, [true, false, nil])
        let moved = ClipAdjust(angle: 12, zoom: 1.4, offsetX: 0.2, offsetY: -0.1)
        p.setFrame(cutID: pair.right, adjust: moved)
        let split = try p.split(atTimeline: t(4500), snap: snap60)
        XCTAssertEqual(p.cuts.map { p.pictureAdjust(for: $0) }, [legacy, moved, moved, nil])
        p.setFrame(cutID: split.left, adjust: moved, fill: false, scope: .source)
        XCTAssertEqual(p.cuts.map { p.pictureAdjust(for: $0) }, [moved, moved, moved, nil])
        XCTAssertEqual(try p.editPlan(sourceURL: url).segments.count, 2)
        p.setFrame(cutID: split.left, adjust: legacy, fill: true, scope: .project)
        XCTAssertTrue(p.cuts.allSatisfy { p.pictureAdjust(for: $0) == legacy && p.pictureFill(for: $0) == true })
    }

    func testFrameControlsRoundTripAndPortraitPlacement() throws {
        let source = clip("frame")
        var edit = project(source)
        let adjust = ClipAdjust(quarterTurns: 1, zoom: 0.5, offsetX: 0.25, offsetY: -0.25)
        edit.setClipAdjust(clipID: source.id, adjust: adjust)
        edit.setClipFill(clipID: source.id, fill: true)
        let saved = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(edit))
        XCTAssertEqual(saved.clipAdjusts?[source.id], adjust)
        XCTAssertEqual(saved.clipFills?[source.id], true)
        XCTAssertTrue(try JSONDecoder().decode(ClipAdjust.self, from: Data("{}".utf8)).isIdentity)
        let size = CGSize(width: 1920, height: 1080)
        let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let transform = JoinLayout.transform(naturalSize: size, preferredTransform: .identity,
                                             targetNaturalSize: size, targetTransform: turn, fill: true, adjust: adjust)
        let rect = CGRect(origin: .zero, size: size).applying(transform.concatenating(turn))
        XCTAssertEqual(rect.midX, 810, accuracy: 0.001)
        XCTAssertEqual(rect.midY, 480, accuracy: 0.001)
        XCTAssertEqual(rect.width, 540, accuracy: 0.001)
        XCTAssertEqual(rect.height, 960, accuracy: 0.001)
    }

    func testRestorationPreviewSkipsOtherDeletedScenesAndPreservesProject() throws {
        var p = project(clip("left"), clip("hidden"), clip("target"), clip("right"))
        p.cuts[1].isDeleted = true
        p.cuts[2].isDeleted = true
        let snapshot = p.cuts
        let one = CMTimeRange(start: t(300), end: t(310))
        let before = p.restorationPreview(snapshot[2], selection: one, restored: false)
        let after = p.restorationPreview(snapshot[2], selection: one, restored: true)
        XCTAssertEqual(before.map { $0.clipID }, [snapshot[0].clipID, snapshot[3].clipID])
        XCTAssertEqual(after.map { $0.range }, [CMTimeRange(start: t(5400), end: t(6000)), one,
                                               CMTimeRange(start: t(0), end: t(600))])
        XCTAssertEqual(p.cuts, snapshot)
        p.cuts[2].isDeleted = false
        XCTAssertTrue(p.restorationPreview(snapshot[2], selection: one, restored: true).isEmpty)
    }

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
        XCTAssertEqual(p.version, EditProject.currentVersion, "migrated to the current format on load")
        XCTAssertTrue(p.cuts.allSatisfy { $0.speed == 1 && $0.volume == 1 && !$0.isMuted }, "fields added in format 2 default for old files")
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

    // MARK: - Trim, reorder, insert

    func testTrimSlidesTheSharedBoundaryOfContiguousPieces() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)                      // pieces 0..5 s | 5..10 s
        let changed = try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(3600), snap: snap60)   // end -> 6 s
        XCTAssertTrue(changed)
        XCTAssertEqual(p.cuts[0].end.seconds, 6)
        XCTAssertEqual(p.cuts[1].start.seconds, 6, "the neighbour's start moves with it")
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0, "total length is unchanged")
        // the other direction, from the right piece's start
        try p.trim(cutID: p.cuts[1].id, edge: .start, to: t(1200), snap: snap60)               // start -> 2 s
        XCTAssertEqual(p.cuts[0].end.seconds, 2)
        XCTAssertEqual(p.cuts[1].start.seconds, 2)
    }

    func testTrimAtAnOuterEdgeKeepsTheTrimmedFootageAsADeletedPiece() throws {
        var p = project(clip("a"))
        try p.trim(cutID: p.cuts[0].id, edge: .start, to: t(600), snap: snap60)        // 1 s
        try p.trim(cutID: p.cuts[1].id, edge: .end, to: t(3000), snap: snap60)         // 5 s  (the kept piece is now cuts[1])
        XCTAssertEqual(p.cuts.map(\.isDeleted), [true, false, true], "what was trimmed off stays on the timeline, deleted")
        XCTAssertEqual(p.cuts[0].start.seconds, 0); XCTAssertEqual(p.cuts[0].end.seconds, 1)
        XCTAssertEqual(p.cuts[1].start.seconds, 1); XCTAssertEqual(p.cuts[1].end.seconds, 5)
        XCTAssertEqual(p.cuts[2].start.seconds, 5); XCTAssertEqual(p.cuts[2].end.seconds, 10)
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(2400)), 0)
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0, "the clip's full length stays visible")
        // dragging the edge back out shrinks the deleted piece; all the way out swallows it
        try p.trim(cutID: p.cuts[1].id, edge: .end, to: t(4800), snap: snap60)         // 8 s
        XCTAssertEqual(p.cuts[2].start.seconds, 8)
        try p.trim(cutID: p.cuts[1].id, edge: .end, to: t(6000), snap: snap60)         // 10 s: the clip's end
        XCTAssertEqual(p.cuts.map(\.isDeleted), [true, false])
        XCTAssertEqual(p.cuts[1].end.seconds, 10)
        XCTAssertThrowsError(try p.trim(cutID: p.cuts[1].id, edge: .end, to: t(6600), snap: { _, x in x }), "past the end of the clip")
        XCTAssertThrowsError(try p.trim(cutID: p.cuts[0].id, edge: .start, to: t(-60), snap: { _, x in x }), "before the start of the clip")
    }

    /// The owner's case after build 84: two pieces of one clip side by side. Dragging the first one's end left leaves the
    /// footage it gave up as a deleted (hatched) piece, and the cut after it stays as it was; dragging it right fills
    /// that piece first and then pushes the boundary into the next cut.
    func testShorteningLeavesADeletedPieceAndLengtheningPushesTheBoundary() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)                      // 0-5 | 5-10
        XCTAssertTrue(try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(2400), snap: snap60))   // end -> 4 s
        XCTAssertEqual(ranges(p), ["0.0-4.0", "4.0-5.0x", "5.0-10.0"], "the second piece keeps its footage")
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0, "nothing after it moves")
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(5400)), 0)
        XCTAssertTrue(try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(1800), snap: snap60))   // further, 3 s: the piece grows
        XCTAssertEqual(ranges(p), ["0.0-3.0", "3.0-5.0x", "5.0-10.0"])
        XCTAssertTrue(try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(3600), snap: snap60))   // right to 6 s: fill, then push
        XCTAssertEqual(ranges(p), ["0.0-6.0", "6.0-10.0"])
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0)
        // the start edge works the same way
        XCTAssertTrue(try p.trim(cutID: p.cuts[1].id, edge: .start, to: t(4200), snap: snap60)) // 6 -> 7 s
        XCTAssertEqual(ranges(p), ["0.0-6.0", "6.0-7.0x", "7.0-10.0"])
        XCTAssertTrue(try p.trim(cutID: p.cuts[2].id, edge: .start, to: t(3000), snap: snap60)) // back left to 5 s
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-10.0"])
        XCTAssertThrowsError(try p.trim(cutID: p.cuts[1].id, edge: .start, to: t(0), snap: snap60), "the cut before keeps a frame")
    }

    /// Shortening the cut after a gap keeps the gap in front of the deleted piece, so the cut does not move.
    func testShorteningTheStartKeepsTheGapInFront() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        p.cuts[1].gapBefore = RationalTime(t(1200))                                             // 2 s gap before 5-10
        let before = p.timelineStart(ofCutAt: 1)
        XCTAssertTrue(try p.trim(cutID: p.cuts[1].id, edge: .start, to: t(3600), snap: snap60)) // 5 -> 6 s
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-6.0x", "6.0-10.0"])
        XCTAssertEqual(p.cuts[1].gapBefore?.seconds ?? 0, 2, accuracy: 1e-9)
        XCTAssertNil(p.cuts[2].gapBefore)
        XCTAssertEqual(CMTimeCompare(p.timelineStart(ofCutAt: 2), CMTimeAdd(before, t(600))), 0, "the kept part stays in place")
        XCTAssertTrue(try p.trim(cutID: p.cuts[2].id, edge: .start, to: t(3000), snap: snap60)) // back to 5 s: the piece goes
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-10.0"])
        XCTAssertEqual(p.cuts[1].gapBefore?.seconds ?? 0, 2, accuracy: 1e-9, "the gap goes back to the cut")
    }

    func testTrimCannotCrossTheOppositeEdgeOrANeighbour() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertThrowsError(try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(0), snap: snap60), "to its own start")
        XCTAssertThrowsError(try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(6000), snap: snap60), "onto the neighbour's end")
        XCTAssertFalse(try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(3000), snap: snap60), "no change is not an error")
    }

    func testTrimWithADeletedNeighbourStillTilesAndKeepsStates() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(2400), snap: snap60)
        XCTAssertEqual(p.cuts.map(\.isDeleted), [false, true])
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(2400)), 0)
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(6000)), 0)
    }

    /// The shape of the reported bug: one 30 s clip cut into A 1 B 2 C 3 (1, 2 and 3 deleted), then B dragged
    /// after C, which gives A 1 2 C B 3. The deleted pieces keep their own footage; only the timeline order changes.
    func movedCutProject() throws -> (project: EditProject, b: UUID) {
        var p = project(clip("a", seconds: 30))
        for seconds in [5.0, 8, 13, 16, 21] { try p.split(atTimeline: CMTime(seconds: seconds, preferredTimescale: 600), snap: snap60) }
        for index in [1, 3, 5] { try p.setDeleted(true, cutID: p.cuts[index].id) }
        let b = p.cuts[2].id
        XCTAssertTrue(try p.moveCut(cutID: b, toIndex: 4))
        return (p, b)
    }

    /// `"0-5"`, `"5-8x"` (deleted) … so a whole arrangement can be compared in one assertion.
    func ranges(_ p: EditProject) -> [String] {
        p.cuts.map { "\($0.start.seconds)-\($0.end.seconds)\($0.isDeleted ? "x" : "")" }
    }

    func testMovingACutLeavesTheDeletedPiecesWhereTheyWere() throws {
        let (p, _) = try movedCutProject()
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-8.0x", "13.0-16.0x", "16.0-21.0", "8.0-13.0", "21.0-30.0x"])
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(18000)), 0)
    }

    /// Dragging the moved cut's start out gives it the second that the deleted piece before it in the footage owns:
    /// that piece shrinks, the clip does not grow, and no second copy of the footage appears.
    func testAMovedCutGrowsLeftIntoItsDeletedNeighbour() throws {
        var (p, b) = try movedCutProject()
        XCTAssertTrue(try p.trim(cutID: b, edge: .start, to: t(4200), snap: snap60))       // 8 s -> 7 s
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-7.0x", "13.0-16.0x", "16.0-21.0", "7.0-13.0", "21.0-30.0x"])
        XCTAssertEqual(p.cuts.count, 6, "no extra piece: the footage was already on the timeline")
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(18000)), 0, "the clip keeps its length")
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(9600)), 0, "but a second more of it plays")
    }

    /// The same to the right: the deleted piece that follows the moved cut in the footage gives up the second.
    func testAMovedCutGrowsRightIntoItsDeletedNeighbour() throws {
        var (p, b) = try movedCutProject()
        XCTAssertTrue(try p.trim(cutID: b, edge: .end, to: t(9000), snap: snap60))         // 13 s -> 15 s
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-8.0x", "15.0-16.0x", "16.0-21.0", "8.0-15.0", "21.0-30.0x"])
        XCTAssertEqual(p.cuts.count, 6)
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(18000)), 0)
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(10200)), 0, "B is 7 s now, so 17 s of the clip plays")
    }

    /// A moved cut can swallow a deleted neighbour whole, and stops at a kept one instead of eating into it.
    func testAMovedCutSwallowsADeletedNeighbourButNotTheKeptFootageBeyondIt() throws {
        var (p, b) = try movedCutProject()
        XCTAssertTrue(try p.trim(cutID: b, edge: .end, to: t(9600), snap: snap60))         // 16 s: the far edge of 2
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-8.0x", "16.0-21.0", "8.0-16.0", "21.0-30.0x"])
        // B starts at 8 s; the deleted piece before it starts at 5 s, so 4.8 s would have to come out of A
        XCTAssertThrowsError(try p.trim(cutID: b, edge: .start, to: t(2880), snap: snap60))
    }

    /// Shrinking a moved cut still works the way it does anywhere else: the footage taken off joins the deleted piece
    /// that already covers the footage next to it (no second piece for the same stretch), and dragging the edge back
    /// out gives it back.
    func testAMovedCutStillShrinksAndTakesTheFootageBack() throws {
        var (p, b) = try movedCutProject()
        XCTAssertTrue(try p.trim(cutID: b, edge: .end, to: t(7200), snap: snap60))         // 13 s -> 12 s
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-8.0x", "12.0-16.0x", "16.0-21.0", "8.0-12.0", "21.0-30.0x"])
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(18000)), 0)
        XCTAssertEqual(CMTimeCompare(p.keptDuration, t(8400)), 0)
        XCTAssertTrue(try p.trim(cutID: b, edge: .end, to: t(7800), snap: snap60))         // back out to 13 s
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-8.0x", "13.0-16.0x", "16.0-21.0", "8.0-13.0", "21.0-30.0x"])
    }

    /// The whole reported sequence in one go: move, grow left, grow right — the timeline length never changes and
    /// no footage is ever owned by two cuts at once.
    func testAMovedCutGrowsBothWaysWithoutDuplicatingFootage() throws {
        var (p, b) = try movedCutProject()
        XCTAssertTrue(try p.trim(cutID: b, edge: .start, to: t(4200), snap: snap60))
        XCTAssertTrue(try p.trim(cutID: b, edge: .end, to: t(9000), snap: snap60))
        XCTAssertEqual(ranges(p), ["0.0-5.0", "5.0-7.0x", "15.0-16.0x", "16.0-21.0", "7.0-15.0", "21.0-30.0x"])
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, t(18000)), 0)
        // every second of the clip is owned exactly once: sorted by footage, the pieces still tile it
        let byFootage = p.cuts.sorted { $0.start.seconds < $1.start.seconds }
        XCTAssertEqual(byFootage.first?.start.seconds, 0)
        XCTAssertEqual(byFootage.last?.end.seconds, 30)
        for (before, after) in zip(byFootage, byFootage.dropFirst()) {
            XCTAssertEqual(before.end.seconds, after.start.seconds, accuracy: 1e-9,
                           "\(before.start.seconds)-\(before.end.seconds) and \(after.start.seconds)-\(after.end.seconds) overlap")
        }
        // and the export follows the same footage: A 0-5, C 16-21, B 7-15, in timeline order
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.map { "\($0.start.seconds)-\($0.end.seconds)" }, ["0.0-5.0", "16.0-21.0", "7.0-15.0"])
    }

    func testMoveCutReordersTheTimelineAndThePlan() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(2400), snap: snap60)          // 0..4 | 4..10
        let first = p.cuts[0].id
        XCTAssertTrue(try p.moveCut(cutID: first, toIndex: 1))
        XCTAssertEqual(p.cuts[1].id, first)
        XCTAssertEqual(p.cuts[0].start.seconds, 4)
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.count, 2, "no longer contiguous, so no merge")
        XCTAssertEqual(plan.segments[0].start.seconds, 4)
        XCTAssertFalse(try p.moveCut(cutID: first, toIndex: 1), "already there")
        XCTAssertEqual(try p.moveCut(cutID: first, toIndex: 99), false, "clamped to the last index it already has")
        XCTAssertThrowsError(try p.moveCut(cutID: UUID(), toIndex: 0))
    }

    func testDuplicateCutPutsACopyAfterItAndMovesTheTransition() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(2400), snap: snap60)          // 0..4 | 4..10
        let first = p.cuts[0].id
        _ = try p.setSpeed(2, cutID: first)
        _ = try p.setVolume(0.5, cutID: first)
        _ = try p.setTransition(0.5, afterCutID: first)
        let before = p.timelineDuration.seconds
        let copy = try p.duplicateCut(cutID: first)
        XCTAssertEqual(p.cuts.count, 3)
        XCTAssertEqual(p.cuts[1].id, copy)
        XCTAssertNotEqual(copy, first)
        XCTAssertEqual(p.cuts[1].start.seconds, 0); XCTAssertEqual(p.cuts[1].end.seconds, 4)
        XCTAssertEqual(p.cuts[1].speed, 2); XCTAssertEqual(p.cuts[1].volume, 0.5)
        XCTAssertNil(p.cuts[0].transitionOut, "the original now meets its copy in a plain cut")
        XCTAssertEqual(p.cuts[1].transitionOut, 0.5, "the copy leads into the next cut with the original's transition")
        XCTAssertGreaterThan(p.timelineDuration.seconds, before + 1.4, "two seconds of timeline were added (less the transition's overlap moving)")
        XCTAssertEqual(try p.editPlan(sourceURL: url).segments.count, 3)
        try p.setDeleted(true, cutID: first)
        XCTAssertFalse(p.canDuplicate(cutID: first), "a deleted cut is not copied")
        XCTAssertThrowsError(try p.duplicateCut(cutID: first))
        XCTAssertThrowsError(try p.duplicateCut(cutID: UUID()))
    }

    func testInsertClipAtBoundaryStartEndAndInsideACut() throws {
        let a = clip("a"), b = clip("b", seconds: 3), c = clip("c", seconds: 2), d = clip("d", seconds: 1)
        var p = project(a)
        try p.insertClip(b, atTimeline: .zero, snap: snap60)                  // at the start
        XCTAssertEqual(p.cuts.map(\.clipID), [b.id, a.id])
        try p.insertClip(c, atTimeline: p.timelineDuration, snap: snap60)     // at the end
        XCTAssertEqual(p.cuts.map(\.clipID), [b.id, a.id, c.id])
        // inside a: 3 s (b) + 5 s => source 5 s of a; the cut of a splits around the new clip
        let before = p.timelineDuration
        let newCut = try p.insertClip(d, atTimeline: t(3 * 600 + 5 * 600), snap: snap60)
        XCTAssertEqual(p.cuts.map(\.clipID), [b.id, a.id, d.id, a.id, c.id])
        XCTAssertEqual(CMTimeCompare(p.timelineDuration, before + t(600)), 0, "adds exactly the clip's length")
        XCTAssertEqual(p.cuts[1].end, p.cuts[3].start, "the two pieces of a meet at the split point")
        XCTAssertEqual(p.cuts[2].id, newCut)
        XCTAssertEqual(p.clips.count, 4)
    }

    func testInsertSnapsTheSplitToAFrameAndKeepsDeletedState() throws {
        let a = clip("a"), b = clip("b", seconds: 2)
        var p = project(a)
        try p.setDeleted(true, cutID: p.cuts[0].id)
        try p.insertClip(b, atTimeline: CMTime(seconds: 4.004, preferredTimescale: 600), snap: snap60)
        XCTAssertEqual(p.cuts.count, 3)
        XCTAssertEqual(p.cuts[0].end, RationalTime(value: 2400, timescale: 600), "snapped to 4.000 s")
        XCTAssertEqual(p.cuts.map(\.isDeleted), [true, false, true])
    }

    // MARK: - Speed, volume, mute

    func testGoldenV2ProjectKeepsSpeedVolumeAndMute() throws {
        let p = try EditProject.decode(fixture("project-v2.json"))
        XCTAssertEqual(p.version, EditProject.currentVersion, "an older file is brought to the current format on load")
        XCTAssertEqual(p.cuts[1].speed, 0.5)
        XCTAssertEqual(p.cuts[1].volume, 1.5)
        XCTAssertTrue(p.cuts[1].isMuted)
        XCTAssertEqual(p.cuts[1].effectiveVolume, 0, "muted wins over volume")
        XCTAssertEqual(p.clips[0].fileSize, 44_340_238)
        XCTAssertEqual(try EditProject.decode(p.jsonData()), p)
    }

    func testSpeedChangesTheTimelineLengthButNotTheSourceRange() throws {
        var p = project(clip("a"))                                   // 10 s
        try p.split(atTimeline: t(3000), snap: snap60)               // 5 s | 5 s
        try p.setSpeed(2, cutID: p.cuts[0].id)                       // first piece plays twice as fast: 2.5 s
        try p.setSpeed(0.5, cutID: p.cuts[1].id)                     // second plays at half speed: 10 s
        XCTAssertEqual(p.cuts[0].duration.seconds, 5, "source length is unchanged")
        XCTAssertEqual(p.cuts[0].timelineDuration.seconds, 2.5, accuracy: 1e-6)
        XCTAssertEqual(p.cuts[1].timelineDuration.seconds, 10, accuracy: 1e-6)
        XCTAssertEqual(p.timelineDuration.seconds, 12.5, accuracy: 1e-6)
        XCTAssertEqual(p.timelineStart(ofCutAt: 1).seconds, 2.5, accuracy: 1e-6)
    }

    func testLocationMapsTimelineToSourceThroughSpeed() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        try p.setSpeed(2, cutID: p.cuts[0].id)                       // timeline 0..2.5 s <-> source 0..5 s
        try p.setSpeed(0.5, cutID: p.cuts[1].id)                     // timeline 2.5..12.5 s <-> source 5..10 s
        let a = p.location(atTimeline: CMTime(seconds: 1.0, preferredTimescale: 600))!
        XCTAssertEqual(a.index, 0)
        XCTAssertEqual(a.sourceTime.seconds, 2.0, accuracy: 1e-6)    // 1 s of timeline = 2 s of source at 2x
        let b = p.location(atTimeline: CMTime(seconds: 4.5, preferredTimescale: 600))!
        XCTAssertEqual(b.index, 1)
        XCTAssertEqual(b.sourceTime.seconds, 6.0, accuracy: 1e-6)    // 2 s into a half-speed cut = 1 s of source
        // and back
        XCTAssertEqual(p.timelineTime(cutIndex: 1, sourceTime: CMTime(seconds: 6, preferredTimescale: 600)).seconds, 4.5, accuracy: 1e-6)
    }

    func testSplitInheritsSpeedAndVolumeAndJoinNeedsEqualSettings() throws {
        var p = project(clip("a"))
        try p.setSpeed(2, cutID: p.cuts[0].id)
        try p.setVolume(0.5, cutID: p.cuts[0].id)
        try p.split(atTimeline: t(1500), snap: snap60)               // 2.5 s of timeline = 5 s of source
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertEqual(p.cuts.map(\.speed), [2, 2])
        XCTAssertEqual(p.cuts.map(\.volume), [0.5, 0.5])
        XCTAssertEqual(p.cuts[0].end.seconds, 5, accuracy: 1e-6)
        try p.setMuted(true, cutID: p.cuts[1].id)
        XCTAssertThrowsError(try p.joinWithNext(cutID: p.cuts[0].id), "different mute state")
        try p.setMuted(false, cutID: p.cuts[1].id)
        try p.joinWithNext(cutID: p.cuts[0].id)
        XCTAssertEqual(p.cuts.count, 1)
    }

    func testFadesClampSplitClearsInnerFadesAndPlanKeepsThem() throws {
        var p = project(clip("a"))
        let id = p.cuts[0].id
        try p.setFades(fadeIn: 9, fadeOut: 0.54, cutID: id)
        XCTAssertEqual(p.cuts[0].fadeIn, 3); XCTAssertEqual(p.cuts[0].fadeOut, 0.5)
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertEqual(p.cuts[0].fadeIn, 3); XCTAssertEqual(p.cuts[0].fadeOut, 0)
        XCTAssertEqual(p.cuts[1].fadeIn, 0); XCTAssertEqual(p.cuts[1].fadeOut, 0.5)
        let plan = try p.editPlan { _ in SourceRef(url: URL(fileURLWithPath: "/a.mov")) }
        XCTAssertEqual(plan.segments.count, 1)                  // the halves are continuous with no fade between: one segment, outer fades kept
        XCTAssertEqual(plan.segments[0].fadeIn, 3); XCTAssertEqual(plan.segments[0].fadeOut, 0.5)
        try p.setFades(fadeIn: 0, fadeOut: 1, cutID: p.cuts[0].id)   // a fade at the join keeps the pieces apart
        let apart = try p.editPlan { _ in SourceRef(url: URL(fileURLWithPath: "/a.mov")) }
        XCTAssertEqual(apart.segments.count, 2)
        // a continuation needs no join fade, a jump does
        var q = project(clip("a"))
        try q.split(atTimeline: t(1800), snap: snap60)
        try q.split(atTimeline: t(3600), snap: snap60)
        try q.setDeleted(true, cutID: q.cuts[1].id)
        let jump = try q.editPlan(source: { _ in SourceRef(url: URL(fileURLWithPath: "/a.mov")) }, joinFade: 0.008)
        XCTAssertEqual(jump.segments.count, 2)
        XCTAssertEqual(jump.segments[0].fadeOut, 0.008); XCTAssertEqual(jump.segments[1].fadeIn, 0.008)
    }

    func testSettingsAreClampedAndNoOpsReportNoChange() throws {
        var p = project(clip("a"))
        let id = p.cuts[0].id
        XCTAssertFalse(try p.setSpeed(1, cutID: id))
        XCTAssertTrue(try p.setSpeed(100, cutID: id)); XCTAssertEqual(p.cuts[0].speed, 16)
        XCTAssertTrue(try p.setSpeed(0.01, cutID: id)); XCTAssertEqual(p.cuts[0].speed, 0.25)
        XCTAssertTrue(try p.setVolume(5, cutID: id)); XCTAssertEqual(p.cuts[0].volume, 2)
        XCTAssertTrue(try p.setVolume(-1, cutID: id)); XCTAssertEqual(p.cuts[0].volume, 0)
        XCTAssertThrowsError(try p.setSpeed(2, cutID: UUID()))
    }

    func testPlanCarriesSpeedAndVolumeAndMergesOnlyEqualPieces() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertEqual(try p.editPlan(sourceURL: url).segments.count, 1, "unchanged pieces merge back")
        try p.setSpeed(2, cutID: p.cuts[1].id)
        try p.setMuted(true, cutID: p.cuts[1].id)
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.count, 2)
        XCTAssertEqual(plan.segments[1].speed, 2)
        XCTAssertEqual(plan.segments[1].volume, 0)
        XCTAssertTrue(plan.segments[1].needsRender)
        XCTAssertFalse(plan.segments[0].needsRender)
        XCTAssertEqual(plan.totalDuration.seconds, 5 + 2.5, accuracy: 1e-6, "output length uses the sped-up duration")
    }

    func testKeptAndFullTimelineMappingsRespectSpeed() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)               // 0..5 | 5..10
        try p.setSpeed(2, cutID: p.cuts[0].id)                       // 2.5 s
        try p.setDeleted(true, cutID: p.cuts[0].id)
        XCTAssertEqual(p.keptTime(forTimeline: CMTime(seconds: 4, preferredTimescale: 600)).seconds, 1.5, accuracy: 1e-6)
        XCTAssertEqual(p.timelineTime(forKept: CMTime(seconds: 1.5, preferredTimescale: 600)).seconds, 4, accuracy: 1e-6)
        XCTAssertEqual(p.keptDuration.seconds, 5, accuracy: 1e-6)
        XCTAssertEqual(p.timelineDuration.seconds, 7.5, accuracy: 1e-6)
    }

    // MARK: - Dissolves

    /// Two clips, each split in two, the second half of the first deleted: kept cuts are a1, (gap) , b0, b1.
    func twoClipProject() throws -> EditProject {
        var p = project(clip("a"), clip("b"))
        try p.split(atTimeline: t(3000), snap: snap60)          // a: 0-5 | 5-10
        try p.setDeleted(true, cutID: p.cuts[1].id)             // a's second half is deleted
        return p
    }

    func testJoinAtAPlayheadBoundaryOnlyWhenTheSameFileRunsOn() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        // the playhead at the split: the two halves are one file, so they join
        XCTAssertEqual(p.boundary(nearTimeline: t(3000), tolerance: 0.25), 0)
        XCTAssertTrue(p.canJoin(boundary: 0))
        try p.joinWithNext(cutID: p.cuts[0].id)
        XCTAssertEqual(p.cuts.count, 1)
        // two different files never join
        var q = project(clip("a"), clip("b"))
        XCTAssertFalse(q.canJoin(boundary: 0))
        XCTAssertThrowsError(try q.joinWithNext(cutID: q.cuts[0].id))
        // a playhead far from any boundary finds nothing
        XCTAssertNil(p.boundary(nearTimeline: t(100), tolerance: 0.25))
    }

    func testAClipsFitOrFillChoiceReachesItsSegments() throws {
        var p = try twoClipProject()
        let a = p.clips[0].id
        XCTAssertNil(try p.editPlan(sourceURL: url).segments[0].source.fill, "no choice: the output decides")
        p.setClipFill(clipID: a, fill: true)
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments[0].source.fill, true)
        XCTAssertNil(plan.segments.last?.source.fill, "the other clip keeps the output's choice")
        p.setClipFill(clipID: a, fill: nil)
        XCTAssertNil(p.clipFills, "back to the output's choice leaves nothing stored")
    }

    func testDissolveNeedsAnotherKeptCutAfterIt() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertTrue(p.canDissolve(afterCutAt: 0), "a plain split of one video can dissolve too")
        XCTAssertFalse(p.canDissolve(afterCutAt: 1), "the last cut has nothing after it")
        XCTAssertNoThrow(try p.setTransition(0.4, afterCutID: p.cuts[0].id))

        var q = try twoClipProject()
        XCTAssertTrue(q.canDissolve(afterCutAt: 0), "a deleted gap before the next kept cut is bridged")
        XCTAssertFalse(q.canDissolve(afterCutAt: 1), "a deleted cut carries no dissolve")
        XCTAssertNoThrow(try q.setTransition(0.5, afterCutID: q.cuts[0].id))
        XCTAssertEqual(q.cuts[0].transitionOut, 0.5)
    }

    func testADissolveOverlapTakesItsLengthOutOfTheTimeline() throws {
        var p = project(clip("a"))                      // a 10 s clip
        let whole = p.timelineDuration.seconds
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertEqual(p.timelineDuration.seconds, whole, accuracy: 0.001, "a plain split keeps the length")
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        XCTAssertEqual(p.timelineDuration.seconds, whole - 0.5, accuracy: 0.001, "a 0.5 s dissolve overlaps 0.5 s")
        XCTAssertEqual(p.keptDuration.seconds, whole - 0.5, accuracy: 0.001)
        XCTAssertEqual(p.timelineStart(ofCutAt: 1).seconds, 5.0 - 0.5, accuracy: 0.001, "the second cut starts 0.5 s early")
        XCTAssertEqual(try p.location(atTimeline: t(2600))?.index, 0, "4.33 s is before the overlap")
        XCTAssertEqual(try p.location(atTimeline: t(2800))?.index, 1, "4.67 s is inside the overlap: the next cut")
    }

    func testThePlanKnowsWhichSegmentEachCutWentInto() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)                       // two cuts of one clip
        var (plan, map) = try p.editPlanWithMap { SourceRef(url: self.url($0)) }
        XCTAssertEqual(plan.segments.count, 1, "an unedited split exports as one segment")
        XCTAssertEqual(map, [0, 0], "both cuts share the segment")
        try p.setDeleted(true, cutID: p.cuts[0].id)
        (plan, map) = try p.editPlanWithMap { SourceRef(url: self.url($0)) }
        XCTAssertEqual(map, [nil, 0], "a deleted cut belongs to no segment")
        var q = project(clip("a"))
        try q.split(atTimeline: t(3000), snap: snap60)
        try q.setTransition(0.4, afterCutID: q.cuts[0].id)
        (plan, map) = try q.editPlanWithMap { SourceRef(url: self.url($0)) }
        XCTAssertEqual(plan.segments.count, 2, "a dissolve keeps the cuts apart")
        XCTAssertEqual(map, [0, 1])
    }

    func testASplitWithADissolveStaysTwoSegmentsInThePlan() throws {
        var p = project(clip("a"))
        try p.split(atTimeline: t(3000), snap: snap60)
        XCTAssertEqual(try p.editPlan(sourceURL: url).segments.count, 1, "without a dissolve a split exports as one piece")
        try p.setTransition(0.4, afterCutID: p.cuts[0].id)
        let plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments.count, 2)
        XCTAssertEqual(plan.segments[0].transitionOut, 0.4)
    }

    func testDissolveLengthIsClampedToTenthsBetweenOneTenthAndOneSecond() throws {
        var p = try twoClipProject()
        let id = p.cuts[0].id
        try p.setTransition(0.02, afterCutID: id); XCTAssertEqual(p.cuts[0].transitionOut, 0.1)
        try p.setTransition(7, afterCutID: id); XCTAssertEqual(p.cuts[0].transitionOut, 1.0)
        try p.setTransition(0.46, afterCutID: id); XCTAssertEqual(p.cuts[0].transitionOut, 0.5)
        XCTAssertFalse(try p.setTransition(0.5, afterCutID: id), "same value is a no-op")
        XCTAssertTrue(try p.setTransition(nil, afterCutID: id)); XCTAssertNil(p.cuts[0].transitionOut)
    }

    func testRetimedCutsCanDissolve() throws {
        var p = try twoClipProject()
        try p.setSpeed(2, cutID: p.cuts[2].id)
        XCTAssertTrue(p.canDissolve(afterCutAt: 0), "a sped-up cut dissolves: its window is rendered at its speed")
        try p.setTransition(0.4, afterCutID: p.cuts[0].id)
        XCTAssertEqual(p.cuts[0].transitionOut, 0.4)
    }

    func testSplitKeepsTheDissolveOnTheRightHalfOnly() throws {
        var p = try twoClipProject()
        try p.setTransition(0.4, afterCutID: p.cuts[0].id)
        try p.split(atTimeline: t(1200), snap: snap60)
        XCTAssertNil(p.cuts[0].transitionOut)
        XCTAssertEqual(p.cuts[1].transitionOut, 0.4)
    }

    func testPlanCarriesOnlyValidDissolvesAndNeverOffTheLastSegment() throws {
        var p = try twoClipProject()
        try p.setTransition(0.4, afterCutID: p.cuts[0].id)
        var plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments[0].transitionOut, 0.4)
        XCTAssertNil(plan.segments.last?.transitionOut)
        // a cut retimed after the dissolve was set keeps its dissolve in the plan
        try p.setSpeed(2, cutID: p.cuts[2].id)
        plan = try p.editPlan(sourceURL: url)
        XCTAssertEqual(plan.segments[0].transitionOut, 0.4)
    }

    func testDissolveSurvivesJSONAndOldFilesDecodeWithoutIt() throws {
        var p = try twoClipProject()
        try p.setTransition(0.7, afterCutID: p.cuts[0].id)
        let back = try EditProject.decode(try p.jsonData())
        XCTAssertEqual(back.cuts[0].transitionOut, 0.7)
        XCTAssertEqual(back.version, EditProject.currentVersion)
        let v2 = try EditProject.decode(fixture("project-v2.json"))
        XCTAssertTrue(v2.cuts.allSatisfy { $0.transitionOut == nil })
    }

    func testResetToOriginalGivesEveryClipOneFullCut() throws {
        var p = try twoClipProject()
        try p.setTransition(0.3, afterCutID: p.cuts[0].id)
        try p.setSpeed(2, cutID: p.cuts[2].id)
        p.resetToOriginal()
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertEqual(p.cuts.map(\.clipID), p.clips.map(\.id))
        XCTAssertTrue(p.cuts.allSatisfy { !$0.isDeleted && $0.speed == 1 && $0.volume == 1 && !$0.isMuted && $0.transitionOut == nil })
        XCTAssertEqual(p.cuts[0].start.seconds, 0); XCTAssertEqual(p.cuts[0].end, p.clips[0].duration)
        XCTAssertEqual(p.keptDuration.seconds, 20)
    }
}

extension EditProjectTests {
    func testTripGroupsAndMapPrivacy() throws {
        func hour(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n * 3600)) }
        XCTAssertEqual(Travel.groups([hour(42), hour(1), nil, hour(41), hour(1), hour(4)]), [[3,0],[1,4,5],[2]])
        XCTAssertEqual(Travel.groups([hour(0), hour(36)]), [[0,1]])
        XCTAssertTrue(Travel.groups([]).isEmpty)
        let a = try XCTUnwrap(PlaceMap(latitude: 33.501, longitude: 126.51, zoom: 12, approximate: true))
        let b = try XCTUnwrap(PlaceMap(latitude: 33.5, longitude: 126.5, zoom: 12, approximate: false))
        XCTAssertEqual(a.tiles.map(\.left), b.tiles.map(\.left))
        XCTAssertEqual(a.tiles.map(\.top), b.tiles.map(\.top))
        XCTAssertNil(PlaceMap(latitude: .nan, longitude: 0, zoom: 9, approximate: false))
        let edge = try XCTUnwrap(PlaceMap(latitude: 0, longitude: 180, zoom: 9, approximate: false))
        XCTAssertTrue(edge.tiles.contains { $0.x == 0 })
        XCTAssertTrue(edge.tiles.contains { $0.x == 511 })
        XCTAssertLessThanOrEqual(edge.tiles.count, 9)
    }

    func testLookMatchingRequiresExplicitOriginal() async throws {
        func recipe(_ flag: String, extra: String = "") async -> BokkiCapture {
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + BokkiCapture.capture)
            item.value = #"{"lutRecipeVersion":"1","lutIdentifier":"shotguide-golden_years_film","lutScope":"full_frame","lutApplied":"\#(flag)","lutIntensity":"0.83"\#(extra)}"# as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return await BokkiCapture.read([item])
        }
        let a = clip("first"), b = clip("second"), c = clip("third")
        let original = await recipe("0"), graded = await recipe("1")
        let duplicate = await recipe("0", extra: #","lutScope":"full_frame""#)
        XCTAssertNil(duplicate.recipe)
        XCTAssertEqual(original.recipe, CutLook(id: "golden_years_film", intensity: 0.83))
        var p = project(a,b,c)
        let captures = [a.id:original, b.id:graded, c.id:original]
        let supported: Set<String> = ["golden_years_film"]
        try p.setDeleted(true, cutID: p.cuts[2].id)
        XCTAssertEqual(p.lookTargets(captures: captures, supported: supported).map(\.clipID), [a.id])
        XCTAssertTrue(p.lookTargets(captures: captures, supported: []).isEmpty)
        try p.setLook(CutLook(id: "tokyo_street"), cutID: p.cuts[0].id)
        XCTAssertTrue(p.lookTargets(captures: captures, supported: supported).isEmpty)
    }

    func testCameraOrderIsOptInAndProtectsEdits() throws {
        var a = clip("a"), b = clip("b"), c = clip("c")
        a.creationDate = Date(timeIntervalSince1970: 20)
        b.creationDate = Date(timeIntervalSince1970: 10)
        c.creationDate = b.creationDate
        var p = project(a, b, c)
        let ids: Set<UUID> = [a.id, b.id, c.id]
        XCTAssertNil(p.captureOrder(cameraIDs: [a.id, b.id]))
        let first = p.cuts[0].id
        try p.setDeleted(true, cutID: first)
        XCTAssertNil(p.captureOrder(cameraIDs: ids))
        try p.setDeleted(false, cutID: first)
        p.orderCaptures(cameraIDs: ids)
        XCTAssertEqual(p.cuts.map(\.clipID), [b.id, c.id, a.id])
        XCTAssertEqual(p.cuts.last?.id, first)
        XCTAssertNil(p.captureOrder(cameraIDs: ids))
    }

    func testSceneRecoveryAfterReopen() throws {
        let a = clip("beach")
        var p = project(a, clip("end"))
        try p.excludeScenes(from: a.id)
        var reopened = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(p))
        let id = reopened.cuts[0].id
        try reopened.restoreScene(id, in: CMTimeRange(start: t(1200), end: t(3000)))
        XCTAssertEqual(reopened.cuts.map(\.isDeleted), [true, false, true, false])
        XCTAssertEqual(reopened.cuts[1].id, id)
        XCTAssertEqual(reopened.keptDuration.seconds, 13)
        XCTAssertEqual(reopened.timelineDuration.seconds, 20)
        XCTAssertEqual(Set(reopened.cuts.map(\.id)).count, 4)
        let plan = try reopened.editPlan(source: { SourceRef(url: self.url($0)) })
        XCTAssertEqual(plan.segments.first?.start.seconds, 2)
        XCTAssertEqual(plan.segments.first?.end.seconds, 5)
    }

    func testRestoreSelectionAllOrNothingAcrossReopen() throws {
        var p = project(clip("a"), clip("b"))
        let id = p.cuts[0].id
        try p.setMuted(true, cutID: id)
        try p.setDeleted(true, cutID: id)
        try p.restoreScene(id, in: CMTimeRange(start: t(1200), end: t(3000)))
        let before = p
        let ids = Set(p.cuts.filter(\.isDeleted).map(\.id))
        XCTAssertEqual(ids.count, 2)
        XCTAssertThrowsError(try p.restoreScenes([]))
        XCTAssertThrowsError(try p.restoreScenes(ids.union([id])))
        XCTAssertThrowsError(try p.restoreScenes(ids.union([UUID()])))
        XCTAssertEqual(p, before)
        XCTAssertEqual(try p.restoreScenes(ids), 0)
        XCTAssertEqual(p.keptDuration, t(12000))
        XCTAssertTrue(p.cuts.prefix(3).allSatisfy { !$0.isDeleted && $0.isMuted })
        XCTAssertEqual(p.cuts.map(\.id), before.cuts.map(\.id))
        let data = try p.jsonData()
        let history = try XCTUnwrap(CutHistory.encode(for: p, savedData: data, undo: [before], redo: []))
        let steps = try XCTUnwrap(CutHistory.restore(history, for: p, savedData: data))
        XCTAssertEqual(steps.undo.map(\.cuts), [before.cuts])
    }

    func testRestorationStepsPreserveEdgesAndRemoveDuplicatePTS() {
        let grid = FrameGrid(times: [t(0), t(10), t(20), CMTime(value: 1, timescale: 30), t(30), t(40)],
                             syncTimes: [t(0)], hasReordering: false, end: t(50))
        XCTAssertEqual(grid.restorationBoundaries(in: CMTimeRange(start: t(10), end: t(30))), [t(10), t(20), t(30)])
        XCTAssertEqual(grid.restorationBoundaries(in: CMTimeRange(start: t(11), end: t(19))), [t(11), t(19)])
        XCTAssertEqual(grid.restorationBoundaries(in: .invalid), [])
    }

    func testLocationAgainstIndividualStartsWithDeletedRunAndDissolve() throws {
        var p = project(clip("a"), clip("b"), clip("c"), clip("d"), clip("e"))
        p.cuts[1].isDeleted = true
        p.cuts[2].isDeleted = true
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        try p.setSpeed(2, cutID: p.cuts[4].id)
        let starts = p.cuts.indices.map { p.timelineStart(ofCutAt: $0) }
        XCTAssertEqual(starts, p.timelineStarts())
        for instant in starts + starts.map({ $0 - t(1) }) + [p.timelineDuration, p.timelineDuration + t(1)] {
            let expected = instant > p.timelineDuration ? nil : starts.lastIndex(where: { $0 <= instant })
            let hit = p.location(atTimeline: instant)
            XCTAssertEqual(hit?.index, expected)
            if let i = expected {
                XCTAssertEqual(hit?.sourceTime, p.cuts[i].start.cmTime + p.cuts[i].sourceOffset(forTimelineOffset: instant - starts[i]))
            }
        }
    }

    func testScrubIndexMatchesCandidateOrderAndTies() {
        for points in [[Double](), [5], [0, 8, 4, 8, 2, 0, 2], [8, 4, 2, 0], [0, 0.25, 0.75, 1]] {
            let index = EditProject.ScrubIndex(points: points)
            for t in stride(from: -1.0, through: 10, by: 0.125) {
                XCTAssertEqual(index.nearest(to: t), points.min { abs($0 - t) < abs($1 - t) })
            }
        }
    }

    func testPlainScrubIndexKeepsLastEdgePriorityAfterSpeedChange() throws {
        var p = project(clip("a"), clip("b"), clip("c"))
        try p.setSpeed(2, cutID: p.cuts[1].id)
        p.cuts[1].isDeleted = true
        let points = p.snapPoints(), index = EditProject.ScrubIndex(p)
        let edges = p.timelineStarts().map(\.seconds) + [p.timelineDuration.seconds]
        for (start, end) in zip(edges, edges.dropFirst()) {
            for time in [start, (start + end) / 2, end] {
                XCTAssertEqual(index.nearest(to: time), points.min { abs($0 - time) < abs($1 - time) })
            }
        }
    }

    func testPlaybackIndexMatchesSequentialMappingAfterRestoration() throws {
        var p = project(clip("a"), clip("b"), clip("c"), clip("d"), clip("e"))
        for i in [0, 2, 4] { p.cuts[i].isDeleted = true }
        try p.setTransition(0.5, afterCutID: p.cuts[1].id)
        func check(_ project: EditProject) {
            let index = EditProject.PlaybackIndex(project)
            let scrub = EditProject.ScrubIndex(project), points = project.snapPoints()
            let instants = stride(from: -1, through: 30001, by: 113).map { t(Int64($0)) }
            for time in instants + [.zero, t(6000), project.keptDuration, project.timelineDuration] {
                XCTAssertEqual(index.timelineTime(forKept: time), project.timelineTime(forKept: time))
                XCTAssertEqual(index.keptTime(forTimeline: time), project.keptTime(forTimeline: time))
                XCTAssertEqual(scrub.nearest(to: time.seconds), points.min { abs($0 - time.seconds) < abs($1 - time.seconds) })
            }
        }
        check(p)
        try p.restoreScenes([p.cuts[0].id, p.cuts[2].id])
        check(p)
        p.cuts[2].gapBefore = RationalTime(t(900))
        check(p)
        for i in p.cuts.indices { p.cuts[i].isDeleted = true }
        p.cuts[2].gapBefore = nil
        check(p)
    }

    func testPracticeMovieIndexMatchesAllSixScans() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for n in 1...6 {
            let url = root.appendingPathComponent("App/Sources/Resources/Samples/sample-\(n).mp4")
            let known = try await FrameGrid.loadPracticeMovie(url)
            let scan = try await FrameGrid.load(url)
            XCTAssertEqual(known.times, scan.times)
            XCTAssertEqual(known.syncTimes, scan.syncTimes)
            XCTAssertEqual(known.cleanSyncTimes, scan.cleanSyncTimes)
            XCTAssertEqual(known.cleanEndTimes, scan.cleanEndTimes)
            XCTAssertEqual(known.hasReordering, scan.hasReordering)
            XCTAssertEqual(known.end, scan.end)
            XCTAssertEqual(known.audioRange, scan.audioRange)
        }
    }

    func testLongTimelineLocation() {
        var p = project(clip("many", seconds: 1))
        let base = p.cuts[0]
        p.cuts = (0..<1000).map { i in
            var cut = base
            cut.id = UUID()
            cut.isDeleted = i > 0 && i < 995
            return cut
        }
        let start = ProcessInfo.processInfo.systemUptime
        for i in stride(from: 0, to: 1000, by: 10) {
            XCTAssertEqual(p.location(atTimeline: t(Int64(i * 600 + 10)))?.index, i)
        }
        let cold = ProcessInfo.processInfo.systemUptime - start
        let index = EditProject.TimelineIndex(p)
        let warm = ProcessInfo.processInfo.systemUptime
        for i in stride(from: 0, to: 1000, by: 10) {
            XCTAssertEqual(index.location(atTimeline: t(Int64(i * 600 + 10)))?.index, i)
        }
        print("1000 cuts / 100 lookups, rebuild vs reuse (ms):", cold * 1000, (ProcessInfo.processInfo.systemUptime - warm) * 1000)
    }

    func testInvalidRecoveryIsAtomic() throws {
        var p = project(clip("test"))
        let id = p.cuts[0].id
        try p.setDeleted(true, cutID: id)
        let snapshot = p
        XCTAssertThrowsError(try p.restoreScene(id, in: CMTimeRange(start: t(0), end: t(6001))))
        XCTAssertEqual(p, snapshot)
        try p.restoreScene(id)
        XCTAssertEqual(p.keptDuration.seconds, 10)
        XCTAssertThrowsError(try p.restoreScene(id))
    }
}

extension EditProjectTests {
    func testReopenedHistoryUndoesPartialRestoreAndKeepsRedo() throws {
        var photo = clip("Photo", seconds: 3)
        photo.assetIdentifier = ClipRef.imagePrefix + "photo.mov"
        let full = project(clip("A"), photo, clip("B"))
        var excluded = full
        let id = full.cuts[1].id
        try excluded.setDeleted(true, cutID: id)
        var partial = excluded
        try partial.restoreScene(id, in: CMTimeRange(start: t(600), end: t(1200)))
        let data = try partial.jsonData()
        let stored = try XCTUnwrap(CutHistory.encode(for: partial, savedData: data, undo: [full, excluded], redo: []))
        let loaded = try EditProject.decode(data)
        let history = try XCTUnwrap(CutHistory.restore(stored, for: loaded, savedData: data))
        XCTAssertEqual(history.undo.map(\.cuts), [full.cuts, excluded.cuts])
        XCTAssertTrue(history.redo.isEmpty)
        let undone = try XCTUnwrap(history.undo.last)
        XCTAssertEqual(undone.keptDuration.seconds, 20)
        let back = try undone.jsonData()
        let redoData = try XCTUnwrap(CutHistory.encode(for: undone, savedData: back, undo: [full], redo: [loaded]))
        let again = try XCTUnwrap(CutHistory.restore(redoData, for: try EditProject.decode(back), savedData: back))
        XCTAssertEqual(again.redo.last?.cuts, loaded.cuts)
        XCTAssertEqual(again.redo.last?.keptDuration.seconds, 21)
        XCTAssertNil(CutHistory.restore(redoData, for: loaded, savedData: data))
        XCTAssertNil(CutHistory.restore(stored, for: full, savedData: data))
        XCTAssertNil(CutHistory.restore(Data(stored.dropLast()), for: loaded, savedData: data))
    }

    func testHistoryIsBoundedAndNeverCrossesMediaOrLayerChanges() throws {
        var current = project(clip("A"), clip("B"))
        var stack = [EditProject]()
        for i in 0..<14 {
            stack.append(current)
            try current.setDeleted(i.isMultiple(of: 2), cutID: current.cuts[1].id)
        }
        let data = try current.jsonData()
        let stored = try XCTUnwrap(CutHistory.encode(for: current, savedData: data, undo: stack, redo: []))
        let history = try XCTUnwrap(CutHistory.restore(stored, for: current, savedData: data))
        XCTAssertEqual(history.undo.count, 10)
        XCTAssertEqual(history.undo.last?.cuts, stack.last?.cuts)
        var layers = current
        _ = try layers.addSubtitle(text: "Private line", atTimeline: t(100), length: t(600))
        XCTAssertNil(try CutHistory.encode(for: layers, savedData: layers.jsonData(), undo: [current], redo: []))
        var added = current
        added.addClip(clip("C"))
        XCTAssertNil(try CutHistory.encode(for: added, savedData: added.jsonData(), undo: [current], redo: []))
    }
}

extension EditProjectTests {
    private func sourceLayerFixture() -> EditProject {
        let source = clip("master")
        var p = project(source)
        let at = RationalTime(t(3000)), zero = RationalTime(t(0)), one = RationalTime(t(600))
        p.subtitles = [SubtitleSegment(start: at, end: RationalTime(t(3600)), text: "line")]
        p.audioClips = [AudioClip(clipID: source.id, displayName: "voice", start: zero, end: one, timelineStart: at)]
        p.overlays = [OverlayClip(clipID: source.id, start: zero, end: one, timelineStart: at)]
        return p
    }

    func testLayersFollowTrimGhostAndRestore() throws {
        let original = sourceLayerFixture()
        var p = original
        try p.trim(cutID: p.cuts[0].id, edge: .start, to: t(1800), snap: snap60)
        p.followSourceLayers(from: original)
        XCTAssertTrue(p.srt().contains("00:00:02,000"))
        let prev = p
        try p.trim(cutID: p.cuts[1].id, edge: .start, to: t(4200), snap: snap60)
        p.followSourceLayers(from: prev)
        XCTAssertTrue(p.srt().isEmpty)
        XCTAssertEqual(p.audioList, original.audioList)
        XCTAssertEqual(p.overlayList, original.overlayList)
        try p.setDeleted(false, cutID: p.cuts[0].id)
        XCTAssertEqual(p.srt(), original.srt())
    }

    func testSourceLayersMirrorDuplicateAndFollowOnlyTheirOccurrence() throws {
        let original = sourceLayerFixture()
        var p = original
        let copy = try p.duplicateCut(cutID: original.cuts[0].id)
        p.followSourceLayers(from: original)
        XCTAssertEqual(p.subtitleList.map(\.start.seconds), [5, 15])
        XCTAssertEqual(p.overlayList.map(\.timelineStart.seconds), [5, 15])
        XCTAssertEqual(p.audioList.map(\.timelineStart.seconds), [5, 15])
        XCTAssertEqual(Set(p.audioList.map(\.id)).count, 2)
        try p.setDeleted(true, cutID: copy)
        XCTAssertEqual(p.srt(), original.srt())
        try p.setDeleted(false, cutID: copy)
        XCTAssertTrue(p.srt().contains("00:00:15,000"))
        try p.setSubtitleText(id: p.subtitleList[1].id, text: "copy")
        let before = p
        try p.moveCut(cutID: copy, toIndex: 0)
        p.followSourceLayers(from: before)
        XCTAssertEqual(p.resolvedSubtitles().map(\.segment.text), ["copy", "line"])
    }

    func testSourceLayersSplitAndReorderAcrossBoundary() throws {
        var p = sourceLayerFixture()
        let original = p
        let ids = try p.split(atTimeline: t(3300), snap: snap60)
        p.followSourceLayers(from: original)
        XCTAssertEqual(p.audioList.count, 1)
        let before = p
        try p.moveCut(cutID: ids.right, toIndex: 0)
        p.followSourceLayers(from: before)
        XCTAssertEqual(p.overlayList.map(\.timelineStart.seconds), [0, 9.5])
        XCTAssertEqual(p.audioList.map(\.start.seconds), [0.5, 0])
        XCTAssertEqual(p.subtitleList.map(\.start.seconds), [0, 9.5])
        XCTAssertEqual(p.subtitleList.map(\.end.seconds), [0.5, 10])
    }
}

extension EditProjectTests {
    func testSourceLayersSurviveSpeedCurveAndRemoval() throws {
        let original = sourceLayerFixture()
        var p = original
        let id = p.cuts[0].id
        try p.setSpeedCurve([SpeedPoint(0, 2), SpeedPoint(1, 2)], cutID: id, snap: snap60)
        p.followSourceLayers(from: original)
        XCTAssertEqual(p.subtitleList.map(\.start.seconds), [2.5])
        XCTAssertEqual(p.audioList.map(\.timelineStart.seconds), [2.5])
        XCTAssertEqual(p.overlayList.map(\.timelineStart.seconds), [2.5])
        let fast = p
        try p.setSpeedCurve(nil, cutID: id, snap: snap60)
        p.followSourceLayers(from: fast)
        XCTAssertEqual(p.subtitleList.map(\.start.seconds), [5])
        XCTAssertEqual(p.subtitleList.map(\.end.seconds), [6])
    }
}

extension EditProjectTests {
    func testReopenDeletedDuplicateAndRestoreWithLayers() throws {
        let original = sourceLayerFixture()
        var edit = original
        let copy = try edit.duplicateCut(cutID: edit.cuts[0].id)
        edit.followSourceLayers(from: original)
        let both = edit
        try edit.setDeleted(true, cutID: copy)
        edit.followSourceLayers(from: both)
        let bytes = try edit.jsonData()
        let history = try XCTUnwrap(CutHistory.encode(for: edit, savedData: bytes, undo: [both], redo: []))
        var reopened = try EditProject.decode(bytes)
        XCTAssertEqual(reopened.srt(), original.srt())
        XCTAssertEqual(CutHistory.restore(history, for: reopened, savedData: bytes)?.undo.last?.cuts, both.cuts)
        try reopened.setDeleted(false, cutID: copy)
        reopened.followSourceLayers(from: edit)
        XCTAssertEqual(reopened.srt(), both.srt())
        XCTAssertEqual(reopened.audioList, both.audioList)
        XCTAssertEqual(reopened.overlayList, both.overlayList)
        XCTAssertNil(try CutHistory.restore(history, for: reopened, savedData: reopened.jsonData()))
    }
}

extension EditProjectTests {
    func testOverlayMotionUsesSourceClockAfterReopen() throws {
        var p = sourceLayerFixture()
        var style = OverlayStyle(opacity: 0, scale: 0.2, centerX: 0.1)
        style.setMotion([.init(time: 1, style: OverlayStyle(opacity: 1, scale: 1, centerX: 0.9)),
                         .init(time: 0, style: style)])
        p.overlays?[0].style = style
        let loaded = try XCTUnwrap(EditProject.decode(p.jsonData()).overlayList.first?.style)
        XCTAssertEqual(loaded.evaluated(at: 0.5).centerX, 0.5, accuracy: 0.001)
        XCTAssertEqual(loaded.evaluated(at: 0.75).opacity, 0.75, accuracy: 0.001)
        XCTAssertEqual(loaded.evaluated(at: 2).scale, 1, accuracy: 0.001)
    }

    func testDuckingFollowsCaptionAndPreservesFades() throws {
        let p = sourceLayerFixture()
        var clip = try XCTUnwrap(p.audioList.first)
        clip.kind = .music
        let range = CMTimeRange(start: .zero, duration: t(6000))
        XCTAssertNil(p.dialogueGain(for: clip, timeline: range, fadeIn: 1, fadeOut: 1))
        clip.duckUnderCaptions = true
        let shape = try XCTUnwrap(p.dialogueGain(for: clip, timeline: range, fadeIn: 1, fadeOut: 1))
        for (time, gain) in [(0.0, 0.0), (2, 1), (5.5, 0.28), (7, 1), (10, 0)] {
            XCTAssertEqual(FadeEnvelope.gain(shape, at: time), gain, accuracy: 0.001)
        }
    }
}

extension EditProjectTests {
    func testDialogueCutIsReversibleAndRejectsRemovingEverything() throws {
        var p = sourceLayerFixture()
        let old = p
        try p.hideReviewedSpeech([CMTimeRange(start: t(3000), end: t(3500)), CMTimeRange(start: t(3400), end: t(3600))], snap: snap60)
        p.followSourceLayers(from: old)
        XCTAssertEqual(p.cuts.map(\.isDeleted), [false, true, false])
        XCTAssertTrue(p.srt().isEmpty)
        XCTAssertEqual(p.audioList, old.audioList)
        let hidden = p
        XCTAssertThrowsError(try p.hideReviewedSpeech([CMTimeRange(start: .zero, end: t(6000))], snap: snap60))
        XCTAssertEqual(p, hidden)
        try p.setDeleted(false, cutID: p.cuts[1].id)
        XCTAssertEqual(p.srt(), old.srt())
    }
}

extension EditProjectTests {
    func testAlternateAngleRequiresCoverageAndKeepsDuration() throws {
        var first = clip("A"), second = clip("B", seconds: 14)
        first.creationDate = Date(timeIntervalSince1970: 100)
        second.creationDate = Date(timeIntervalSince1970: 98)
        let p = project(first, second)
        let shot = try XCTUnwrap(p.alternateShot(for: p.cuts[0], camera: second, snap: snap60))
        XCTAssertEqual(shot.start.seconds, 2)
        XCTAssertEqual(shot.timelineDuration, p.cuts[0].timelineDuration)
        second.creationDate = Date(timeIntervalSince1970: 102)
        XCTAssertNil(p.alternateShot(for: p.cuts[0], camera: second, snap: snap60))
    }

    func testColorScopeAndGradeCache() throws {
        let a = clip("A"), b = clip("B")
        var p = project(a, b)
        let id = p.cuts[0].id
        _ = try p.duplicateCut(cutID: id)
        let look = CutLook(id: "editor-neutral", adjustments: ["warmth": -0.3])
        try p.setLook(look, cutID: id, sameSource: true)
        XCTAssertEqual(try EditProject.decode(p.jsonData()).cuts.map(\.look), [look, look, nil])
        XCTAssertNotEqual(look.renderKey, CutLook(id: look.id).renderKey)
    }

    func testImportedCubeDomainAndLength() throws {
        let valid = "LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1"
        XCTAssertEqual(try Look(cube: Data(valid.utf8), id: "test").rgba, Look.identity(size: 2).rgba)
        for invalid in [valid + "\n0 0 0", "DOMAIN_MAX 2 2 2\n" + valid, String(valid.dropLast()), valid.replacingOccurrences(of: "0 0 0", with: "nan 0 0")] {
            XCTAssertThrowsError(try Look(cube: Data(invalid.utf8), id: "bad"))
        }
    }
}

extension EditProjectTests {
    func testHSLBandIgnoresNeutralAndOppositeColors() throws {
        XCTAssertNil(LookGrader.hslTable([:]))
        let data = try XCTUnwrap(LookGrader.hslTable(["hslS0": -1]))
        func color(_ r: Int, _ g: Int, _ b: Int) -> [Float] {
            let index = 4 * (r + 17 * g + 289 * b)
            return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)[index..<(index + 3)]) }
        }
        XCTAssertEqual(color(16, 0, 0), [0.5, 0.5, 0.5])
        XCTAssertEqual(color(8, 8, 8), [0.5, 0.5, 0.5])
        XCTAssertEqual(color(0, 16, 16), [0, 1, 1])
    }
}

extension EditProjectTests {
    func testReplacingFootageKeepsSourceAnchoredCaption() throws {
        let a = clip("A"), b = clip("B")
        var p = project(a, b)
        let cut = p.cuts[0]
        let offset = RationalTime(CMTime(value: 1, timescale: 1))
        var cue = SubtitleSegment(start: RationalTime(.zero), end: offset, text: "말")
        cue.anchorClipID = a.id
        cue.anchorSource = offset
        p.subtitles = [cue]
        let shot = try XCTUnwrap(p.alternateShot(for: cut, camera: b, audioOffset: 0, snap: snap60))
        p.preserveCaptionsBeforeReplacing(cut)
        p.cuts[0] = shot
        let loaded = try EditProject.decode(p.jsonData())
        XCTAssertEqual(loaded.resolvedSubtitles().first?.start, offset.cmTime)
        XCTAssertEqual(loaded.resolvedSubtitles().first?.segment.text, "말")
    }

    func testCameraAudioOffsetAndAmbiguity() {
        var samples = [Float]()
        for i in 0..<900 {
            let product: Int = i * i + 151 * i
            samples.append(Float(product % 1021) / 1021)
        }
        let second = Array(repeating: Float.zero, count: 47) + samples.map { $0 * 0.5 }
        XCTAssertEqual(StudioAnalysis.lag(reference: samples, camera: second, start: 0), 47)
        XCTAssertEqual(StudioAnalysis.lag(reference: second, camera: samples, start: 50, guess: -47), -47)
        XCTAssertNil(StudioAnalysis.lag(reference: samples, camera: samples + samples, start: 0))
        XCTAssertNil(StudioAnalysis.lag(reference: samples, camera: .init(repeating: 0, count: 900), start: 0))
    }

    func testBeatCandidatesAndTempo() {
        var rms = Array(repeating: 0.001, count: 400)
        for i in stride(from: 5, to: 400, by: 50) { rms[i] = 0.7 }
        XCTAssertEqual(StudioAnalysis.tempo(StudioAnalysis.onsets(rms)), 120)
        XCTAssertNil(StudioAnalysis.tempo([1, 3]))
    }

    func testCustomCurveAndInputRoundTrip() throws {
        let look = CutLook(id: "editor-neutral", adjustments: ["knot36": 0.19], inputLUT: "user-camera")
        XCTAssertEqual(LookGrader.knots(look.adjustments!), [0,25,36,50,75,100])
        XCTAssertEqual(LookGrader.level(36, look.adjustments!), 0.55, accuracy: 0.00001)
        XCTAssertEqual(try JSONDecoder().decode(CutLook.self, from: JSONEncoder().encode(look)), look)
        XCTAssertNotEqual(look.renderKey, CutLook(id: look.id, adjustments: look.adjustments).renderKey)
        XCTAssertNil(CutLook(id: "user-camera", inputLUT: "user-camera").inputLUT)
    }

    func testCaptionWordRangesAndPersistence() throws {
        let text = "첫   문장\n🇰🇷  둘째"
        XCTAssertEqual(CaptionWords.ranges(text).map { String(text[$0]) }, ["첫","문장","🇰🇷","둘째"])
        var style = SubtitleStyle.default
        style.wordHighlight = true
        XCTAssertEqual(try JSONDecoder().decode(SubtitleStyle.self, from: JSONEncoder().encode(style)), style)
    }
}

extension EditProjectTests {
    func testIrregularFrameSequenceAndCancelledOutput() async throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let times = [0,2,6].map { CMTime(value: Int64($0) * 1001, timescale: 30000) }
        let end = CMTime(value: 10010, timescale: 30000)
        do {
            try await StillMovie.sequence(times: [.zero, end, .zero], duration: end, alpha: false, to: out) { _ in
                XCTFail("Invalid timestamps should fail before decoding")
                throw CancellationError()
            }
            XCTFail("Non-monotonic timestamps accepted")
        } catch is CoreError {}
        let make: (Int) throws -> CGImage = { i in
            try XCTUnwrap(SubtitleBurn.image(text: "\(i)", style: .default, size: CGSize(width: 320, height: 240)))
        }
        do {
            try await StillMovie.sequence(times: times, duration: end, alpha: false, to: out) { index in
                if index == 1 { throw CancellationError() }
                return try make(index)
            }
            XCTFail("Cancelled render committed a file")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        try await StillMovie.sequence(times: times, duration: end, alpha: false, to: out) { try make($0) }
        let grid = try await FrameGrid.load(out)
        XCTAssertEqual(grid.count, times.count)
        for (a,b) in zip(grid.times, times) { XCTAssertEqual(a.seconds, b.seconds, accuracy: 0.0001) }
        XCTAssertEqual(grid.end.seconds, end.seconds, accuracy: 0.0001)
    }
}
