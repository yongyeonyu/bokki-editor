import CoreMedia
import XCTest
@testable import BOKKICore

final class TracksTests: XCTestCase {
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    func rt(_ s: Double) -> RationalTime { RationalTime(value: Int64(s * 600), timescale: 600) }
    func clip(_ name: String, _ seconds: Int64) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: seconds * 600, timescale: 600))
    }
    let snap: (ClipRef, CMTime) -> CMTime = { _, x in CMTime(value: Int64((x.seconds * 30).rounded()) * 20, timescale: 600) }

    /// A project the old way: three cuts of one clip, the middle one deleted, a dissolve over the gap, then a second clip.
    func legacyProject() throws -> EditProject {
        var p = EditProject(name: "legacy")
        p.addClip(clip("a", 10)); p.addClip(clip("b", 6))
        try p.split(atTimeline: t(3), snap: snap)
        try p.split(atTimeline: t(6), snap: snap)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        return p
    }

    func testPlacementsMatchTheOldSingleTrackLayout() throws {
        let p = try legacyProject()
        let placed = p.placements()
        XCTAssertEqual(placed.count, p.cuts.count)
        for (i, place) in placed.enumerated() {
            XCTAssertEqual(place.start.seconds, p.timelineStart(ofCutAt: i).seconds, accuracy: 1e-9, "cut \(i) starts where it always did")
            XCTAssertEqual(place.trackID, Track.defaultVideoID)
            XCTAssertFalse(place.isExplicit)
        }
        XCTAssertEqual(p.placedDuration.seconds, p.timelineDuration.seconds, accuracy: 1e-9)
        XCTAssertTrue(p.overlappingCuts().isEmpty)
    }

    func testAnExplicitStartLeavesAGapAndLaterCutsFollowIt() throws {
        var p = EditProject(name: "gap")
        p.addClip(clip("a", 10))
        try p.split(atTimeline: t(4), snap: snap)                          // cuts: 0-4, 4-10
        p.cuts[1].gapBefore = rt(3)                                        // 3 s of gap after the first cut
        let placed = p.placements()
        XCTAssertEqual(placed[0].end.seconds, 4, accuracy: 1e-9)
        XCTAssertEqual(placed[1].start.seconds, 7, accuracy: 1e-9)
        XCTAssertTrue(placed[1].isExplicit)
        XCTAssertEqual(p.placedDuration.seconds, 13, accuracy: 1e-9)
        XCTAssertTrue(p.overlappingCuts().isEmpty)
    }

    func testCutsOnDifferentTracksMayOverlapButNotOnOneTrack() throws {
        var p = EditProject(name: "tracks")
        p.addClip(clip("a", 10)); p.addClip(clip("b", 5))
        let v2 = Track(kind: .video, order: 1)
        p.tracks = [v2]
        p.cuts[1].trackID = v2.id
        p.cuts[1].gapBefore = rt(2)                                        // on its own track b starts at 2 s: over a from 2 s to 7 s
        XCTAssertEqual(p.placements()[1].trackID, v2.id)
        XCTAssertEqual(p.placements()[1].start.seconds, 2, accuracy: 1e-9)
        XCTAssertTrue(p.overlappingCuts().isEmpty, "different tracks")
        XCTAssertEqual(p.placedDuration.seconds, 10, accuracy: 1e-9)
        p.cuts[1].trackID = nil                                            // same track: it follows a, 2 s after its end
        XCTAssertEqual(p.placements()[1].start.seconds, 12, accuracy: 1e-9)
        XCTAssertTrue(p.overlappingCuts().isEmpty, "one track never overlaps itself")
    }

    func testAMissingTrackFallsBackToTheDefaultOne() throws {
        var p = EditProject(name: "orphan")
        p.addClip(clip("a", 4))
        p.cuts[0].trackID = UUID()                                          // a track that does not exist
        XCTAssertEqual(p.placements()[0].trackID, Track.defaultVideoID)
        XCTAssertTrue(p.effectiveTracks.contains { $0.id == Track.defaultVideoID })
        XCTAssertTrue(p.effectiveTracks.contains { $0.id == Track.defaultAudioID })
    }

    func testTracksAndPlacementSurviveJSONAndOlderFilesDecodeWithoutThem() throws {
        var p = EditProject(name: "json")
        p.addClip(clip("a", 10)); p.addClip(clip("b", 5))
        let v2 = Track(kind: .video, order: 1, isMuted: true)
        p.tracks = [v2]
        p.cuts[1].trackID = v2.id
        p.cuts[1].gapBefore = rt(2.5)
        let back = try EditProject.decode(try p.jsonData())
        XCTAssertEqual(back.version, EditProject.currentVersion)
        XCTAssertEqual(back.tracks, [v2])
        XCTAssertEqual(back.cuts[1].trackID, v2.id)
        XCTAssertEqual(back.cuts[1].gapBefore?.seconds ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertNil(back.cuts[0].trackID)

        // a project written before tracks existed (no tracks, no placement keys) opens with the defaults
        var old = try JSONSerialization.jsonObject(with: try p.jsonData()) as! [String: Any]
        old["version"] = 5; old.removeValue(forKey: "tracks")
        old["cuts"] = (old["cuts"] as! [[String: Any]]).map { var c = $0; c.removeValue(forKey: "trackID"); c.removeValue(forKey: "gapBefore"); return c }
        let loaded = try EditProject.decode(try JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(loaded.tracks)
        XCTAssertTrue(loaded.cuts.allSatisfy { $0.trackID == nil && $0.gapBefore == nil })
        XCTAssertEqual(loaded.placements().map(\.trackID), [Track.defaultVideoID, Track.defaultVideoID])
    }

    // MARK: the placement-aware timeline functions agree with the sequential ones on every old project

    func testGenericTimelineFunctionsEqualTheSequentialOnes() throws {
        // (the sequential kept-time functions ignore dissolve overlaps, so the comparison uses projects without dissolves)
        var noDissolve = try legacyProject()
        try noDissolve.setTransition(nil, afterCutID: noDissolve.cuts[0].id)
        var projects = [noDissolve]
        var p = EditProject(name: "more")
        p.addClip(clip("a", 12)); p.addClip(clip("b", 7))
        try p.split(atTimeline: t(2), snap: snap); try p.split(atTimeline: t(9), snap: snap)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        try p.setDeleted(true, cutID: p.cuts[3].id)
        projects.append(p)
        for project in projects {
            XCTAssertEqual(project.genericKeptTimelineRanges().map { [$0.start.seconds, $0.end.seconds] }, project.keptTimelineRanges().map { [$0.start.seconds, $0.end.seconds] })
            XCTAssertEqual(project.genericKeptTime(forTimeline: project.placedDuration).seconds, project.keptDuration.seconds, accuracy: 1e-9)
            var x = 0.0
            while x <= project.timelineDuration.seconds {
                let time = t(x)
                XCTAssertEqual(project.genericKeptTime(forTimeline: time).seconds, project.keptTime(forTimeline: time).seconds, accuracy: 1e-9, "keptTime at \(x)")
                XCTAssertEqual(project.genericTimelineTime(forKept: time).seconds, project.timelineTime(forKept: time).seconds, accuracy: 1e-9, "timelineTime at \(x)")
                let a = project.genericLocation(atTimeline: time), b = project.location(atTimeline: time)
                XCTAssertEqual(a?.index, b?.index, "cut at \(x)")
                XCTAssertEqual(a?.sourceTime.seconds ?? -1, b?.sourceTime.seconds ?? -1, accuracy: 1e-9)
                x += 0.1
            }
        }
    }

    func testAGapShowsInTheTimelineFunctions() throws {
        var p = EditProject(name: "gap")
        p.addClip(clip("a", 10))
        try p.split(atTimeline: t(4), snap: snap)                          // 0-4, 4-10
        p.cuts[1].gapBefore = rt(3)                                        // gap 4..7
        XCTAssertEqual(p.timelineDuration.seconds, 13, accuracy: 1e-9)
        XCTAssertEqual(p.timelineStart(ofCutAt: 1).seconds, 7, accuracy: 1e-9)
        XCTAssertNil(p.location(atTimeline: t(5)), "a gap has no cut")
        XCTAssertEqual(p.location(atTimeline: t(8))?.index, 1)
        XCTAssertEqual(p.location(atTimeline: t(8))?.sourceTime.seconds ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(p.keptDuration.seconds, 13, accuracy: 1e-9, "the gap is part of the output")
        // deleting the second cut closes its space up but keeps the gap before it
        try p.setDeleted(true, cutID: p.cuts[1].id)
        XCTAssertEqual(p.keptDuration.seconds, 7, accuracy: 1e-9, "4 s of cut + 3 s of gap, the deleted 6 s is closed up")
        XCTAssertEqual(p.keptTime(forTimeline: t(12)).seconds, 7, accuracy: 1e-9, "4 s of cut + 3 s of gap")
    }

    // MARK: gap operations

    func gapProject() throws -> EditProject {
        var p = EditProject(name: "gaps")
        p.addClip(clip("a", 10))
        return p
    }

    func testInsertGapInTheMiddleOfACutSplitsAndShifts() throws {
        var p = try gapProject()
        let id = try p.insertGap(atTimeline: t(4), length: t(2), snap: snap)
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertEqual(p.cuts[1].id, id)
        XCTAssertEqual(p.cuts[1].gapBefore?.seconds ?? 0, 2, accuracy: 1e-9)
        XCTAssertNil(p.cuts[0].gapBefore)
        XCTAssertEqual(p.timelineDuration.seconds, 12, accuracy: 1e-9)
        XCTAssertEqual(p.gap(atTimeline: t(5))?.range.start.seconds ?? -1, 4, accuracy: 1e-9)
        XCTAssertEqual(p.gap(atTimeline: t(5))?.range.end.seconds ?? -1, 6, accuracy: 1e-9)
        XCTAssertNil(p.gap(atTimeline: t(3)))
        XCTAssertNil(p.gap(atTimeline: t(6)), "the end of the gap is the next cut")
    }

    func testInsertGapAtABoundaryAndInsideAGapAccumulates() throws {
        var p = try gapProject()
        try p.split(atTimeline: t(4), snap: snap)
        try p.insertGap(atTimeline: t(4), length: t(1), snap: snap)          // exactly at the boundary: before cut 1
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertEqual(p.cuts[1].gapBefore?.seconds ?? 0, 1, accuracy: 1e-9)
        try p.insertGap(atTimeline: t(4.5), length: t(0.5), snap: snap)      // inside the gap: it grows
        XCTAssertEqual(p.cuts[1].gapBefore?.seconds ?? 0, 1.5, accuracy: 1e-9)
        try p.insertGap(atTimeline: t(0), length: t(1), snap: snap)          // a leading gap
        XCTAssertEqual(p.cuts[0].gapBefore?.seconds ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(p.timelineDuration.seconds, 10 + 1.5 + 1, accuracy: 1e-9)
    }

    func testAGapAtTheEndIsRefused() throws {
        var p = try gapProject()
        XCTAssertThrowsError(try p.insertGap(atTimeline: t(10), length: t(1), snap: snap))
        XCTAssertThrowsError(try p.insertGap(atTimeline: t(20), length: t(1), snap: snap))
        XCTAssertThrowsError(try p.insertGap(atTimeline: t(2), length: t(0), snap: snap), "no length, no gap")
    }

    func testRemoveGapClosesItAndTheOldLayoutReturns() throws {
        var p = try gapProject()
        let before = p.timelineDuration.seconds
        let id = try p.insertGap(atTimeline: t(4), length: t(2), snap: snap)
        try p.removeGap(beforeCutID: id)
        XCTAssertEqual(p.timelineDuration.seconds, before, accuracy: 1e-9)
        XCTAssertFalse(p.hasExplicitPlacement, "no gap left: back to the sequential layout")
        XCTAssertThrowsError(try p.removeGap(beforeCutID: id), "nothing to remove twice")
    }

    func testTheGapStaysWhenEarlierCutsChange() throws {
        var p = try gapProject()
        try p.insertGap(atTimeline: t(4), length: t(2), snap: snap)          // cut0 0-4, gap 2 s, cut1 4-10 at 6 s
        let after = p.cuts[1].id
        try p.trim(cutID: p.cuts[0].id, edge: .end, to: t(3), snap: snap)    // cut0 now 0-3
        let i = p.cuts.firstIndex { $0.id == after }!
        // the second trimmed off stays as a deleted piece after cut0, so the gap and the cut after it do not move
        XCTAssertTrue(p.cuts[1].isDeleted)
        XCTAssertEqual(p.timelineStart(ofCutAt: i).seconds, 3 + 1 + 2, accuracy: 1e-9, "the 2 s gap stays where it was")
        // splitting the cut after the gap leaves the gap before its first piece
        try p.split(atTimeline: t(8.5), snap: snap)
        XCTAssertEqual(p.cuts[2].gapBefore?.seconds ?? 0, 2, accuracy: 1e-9)
        XCTAssertNil(p.cuts[3].gapBefore)
    }

    func testAGapBlocksDissolves() throws {
        var p = try legacyProject()
        XCTAssertTrue(p.canDissolve(afterCutAt: 0))
        let id = try p.insertGap(atTimeline: t(3.5), length: t(1), snap: snap)   // inside deleted middle? find a boundary cut instead
        _ = id
        XCTAssertNil(p.cuts[0].transitionOut, "a dissolve cannot reach across an empty stretch")
    }

    func testPlanHasAGapSegmentBetweenTheCuts() throws {
        var p = try gapProject()
        try p.insertGap(atTimeline: t(4), length: t(2), snap: snap)
        let plan = try p.editPlan(sourceURL: { _ in URL(fileURLWithPath: "/tmp/a.mov") })
        XCTAssertEqual(plan.segments.count, 3)
        XCTAssertEqual(plan.segments.map(\.filler), [false, true, false])
        XCTAssertEqual(plan.segments[1].duration.seconds, 2, accuracy: 1e-9)
        XCTAssertEqual(plan.totalDuration.seconds, 12, accuracy: 1e-9)
    }

    func testMovingAVideoMovesAllItsCutsBeforeAnother() throws {
        var p = EditProject(name: "order")
        let a = clip("a", 10), b = clip("b", 6), c = clip("c", 4)
        p.addClip(a); p.addClip(b); p.addClip(c)
        try p.split(atTimeline: t(5), snap: snap)                          // a0 a1 b c
        try p.insertGap(atTimeline: t(5), length: t(1), snap: snap)        // gap before a1
        let names = { p.cuts.map { p.clip($0.clipID)!.assetIdentifier } }
        XCTAssertEqual(names(), ["a", "a", "b", "c"])
        XCTAssertTrue(try p.moveClipCuts(clipID: c.id, before: a.id))
        XCTAssertEqual(names(), ["c", "a", "a", "b"])
        XCTAssertTrue(try p.moveClipCuts(clipID: a.id, before: nil))
        XCTAssertEqual(names(), ["c", "b", "a", "a"])
        XCTAssertEqual(p.cuts[3].gapBefore?.seconds ?? 0, 1, accuracy: 1e-9, "the gap travelled with its cut")
        XCTAssertFalse(try p.moveClipCuts(clipID: a.id, before: nil), "already last")
        XCTAssertFalse(try p.moveClipCuts(clipID: a.id, before: a.id))
    }
}

final class OverlayTests: XCTestCase {
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    func clip(_ name: String, _ seconds: Int64) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: seconds * 600, timescale: 600))
    }

    func testAddMoveStyleTrimAndRemoveAnOverlay() throws {
        var p = EditProject(name: "o")
        let base = clip("base", 20), top = clip("top", 6)
        p.addClip(base)
        let id = try p.addOverlay(top, atTimeline: t(5))
        XCTAssertEqual(p.overlayList.count, 1)
        XCTAssertEqual(p.cuts.count, 1, "the overlay is not a base cut")
        XCTAssertEqual(p.overlayList[0].timelineStart.seconds, 5, accuracy: 1e-9)
        XCTAssertEqual(p.overlayList[0].timelineEnd.seconds, 11, accuracy: 1e-9)
        XCTAssertTrue(p.overlayList[0].isMuted, "overlay sound is off by default")
        try p.setOverlayStyle(OverlayStyle(opacity: 0.5, scale: 5, centerX: -1, centerY: 2), overlayID: id)
        XCTAssertEqual(p.overlayList[0].style, OverlayStyle(opacity: 0.5, scale: 1, centerX: 0, centerY: 1), "values are clamped")
        try p.moveOverlay(overlayID: id, toTimeline: t(8))
        try p.trimOverlay(overlayID: id, start: t(1), end: t(4), clipDuration: top.duration.cmTime)
        XCTAssertEqual(p.overlayList[0].timelineEnd.seconds, 8 + 3, accuracy: 1e-9)
        try p.setOverlayAudio(muted: false, volume: 0.5, overlayID: id)
        XCTAssertEqual(p.overlayList[0].effectiveVolume, 0.5, accuracy: 1e-9)
        // JSON round trip
        let back = try EditProject.decode(try p.jsonData())
        XCTAssertEqual(back.overlayList, p.overlayList)
        try p.removeOverlay(overlayID: id)
        XCTAssertNil(p.overlays)
        XCTAssertThrowsError(try p.removeOverlay(overlayID: id))
    }

    func testMovingACutToTheOverlayTrackClosesTheBaseAndKeepsItsPlace() throws {
        var p = EditProject(name: "move")
        p.addClip(clip("a", 10)); p.addClip(clip("b", 4))
        let b = p.cuts[1].id
        let overlay = try p.moveCutToOverlay(cutID: b)
        XCTAssertEqual(p.cuts.count, 1)
        XCTAssertEqual(p.overlayList.first?.id, overlay)
        XCTAssertEqual(p.overlayList[0].timelineStart.seconds, 10, accuracy: 1e-9, "it keeps the time it had")
        XCTAssertEqual(p.timelineDuration.seconds, 10, accuracy: 1e-9)
        XCTAssertThrowsError(try p.moveCutToOverlay(cutID: p.cuts[0].id), "the base keeps at least one cut")
    }

    func testOverlayOnlyVideosDoNotBecomeBaseCutsOnReset() throws {
        var p = EditProject(name: "reset")
        let base = clip("base", 10), top = clip("top", 5)
        p.addClip(base)
        try p.addOverlay(top, atTimeline: t(2))
        p.resetToOriginal()
        XCTAssertEqual(p.cuts.count, 1)
        XCTAssertEqual(p.cuts[0].clipID, base.id)
        p.removeClip(top.id)
        XCTAssertNil(p.overlays, "removing a video removes its overlays")
    }

    func testOutputStartFollowsTheRippleOfDeletedCuts() throws {
        var p = EditProject(name: "ripple")
        p.addClip(clip("a", 10))
        try p.split(atTimeline: t(2), snap: { _, x in x })
        try p.setDeleted(true, cutID: p.cuts[0].id)                        // first 2 s deleted
        try p.addOverlay(clip("top", 3), atTimeline: t(5))
        XCTAssertEqual(p.outputStart(of: p.overlayList[0]).seconds, 3, accuracy: 1e-9, "5 s on the full timeline is 3 s in the output")
    }
}

extension OverlayTests {
    func testPlanCarriesOverlaysAndExtendsTheBaseWithBlackWhenTheyRunPastIt() throws {
        var p = EditProject(name: "plan")
        p.addClip(clip("base", 10))
        let top = clip("top", 8)
        try p.addOverlay(top, atTimeline: t(6), style: OverlayStyle(opacity: 0.8, scale: 0.3, centerX: 0.8, centerY: 0.2))   // 6..14: 4 s past the base
        let plan = try p.editPlan(sourceURL: { URL(fileURLWithPath: "/tmp/\($0.assetIdentifier).mov") })
        XCTAssertEqual(plan.overlays.count, 1)
        XCTAssertEqual(plan.overlays[0].outputStart.seconds, 6, accuracy: 1e-9)
        XCTAssertEqual(plan.overlays[0].volume, 0, "muted by default")
        XCTAssertEqual(plan.segments.map(\.filler), [false, true], "black base under the part that runs past the end")
        XCTAssertEqual(plan.segments[1].duration.seconds, 4, accuracy: 1e-9)
        XCTAssertEqual(plan.totalDuration.seconds, 14, accuracy: 1e-9)
        let data = try JSONEncoder().encode(plan)
        XCTAssertEqual(try JSONDecoder().decode(EditPlan.self, from: data).overlays, plan.overlays)
        // a plan written before overlays existed has none
        let old = try JSONSerialization.data(withJSONObject: ["segments": [Any]()])
        XCTAssertTrue(try JSONDecoder().decode(EditPlan.self, from: old).overlays.isEmpty)
    }
}

extension OverlayTests {
    func testTrimmingAnOverlayKeepsTheRemainingPictureInPlace() throws {
        var p = EditProject(name: "trim")
        p.addClip(clip("base", 20))
        let top = clip("top", 8)
        let id = try p.addOverlay(top, atTimeline: t(5))                      // shows top 0..8 at 5..13
        try p.trimOverlayEdge(overlayID: id, edge: .start, bySeconds: 2, clipDuration: top.duration.cmTime)
        XCTAssertEqual(p.overlayList[0].start.seconds, 2, accuracy: 1e-9)
        XCTAssertEqual(p.overlayList[0].timelineStart.seconds, 7, accuracy: 1e-9, "the picture at top 2 s still shows at 7 s")
        XCTAssertEqual(p.overlayList[0].timelineEnd.seconds, 13, accuracy: 1e-9)
        try p.trimOverlayEdge(overlayID: id, edge: .end, bySeconds: -1.5, clipDuration: top.duration.cmTime)
        XCTAssertEqual(p.overlayList[0].timelineEnd.seconds, 11.5, accuracy: 1e-9)
        try p.trimOverlayEdge(overlayID: id, edge: .end, bySeconds: 100, clipDuration: top.duration.cmTime)
        XCTAssertEqual(p.overlayList[0].end.seconds, 8, accuracy: 1e-9, "never past the end of the video")
        try p.trimOverlayEdge(overlayID: id, edge: .start, bySeconds: 100, clipDuration: top.duration.cmTime)
        XCTAssertGreaterThan(p.overlayList[0].duration.seconds, 0, "something always remains")
        try p.trimOverlayEdge(overlayID: id, edge: .start, bySeconds: -100, clipDuration: top.duration.cmTime)
        XCTAssertEqual(p.overlayList[0].start.seconds, 0, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(p.overlayList[0].timelineStart.seconds, 0)
    }
}

final class AudioTrackTests: XCTestCase {
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    func clip(_ name: String, _ seconds: Int64) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: seconds * 600, timescale: 600))
    }

    func testMusicVideoSoundLookMoveTrimRemove() throws {
        var p = EditProject(name: "a")
        p.addClip(clip("base", 30))
        let music = AudioClip(fileName: "m.m4a", displayName: "m", start: RationalTime(.zero), end: RationalTime(t(20)), timelineStart: RationalTime(t(4)))
        let id = try p.addAudio(music)
        XCTAssertEqual(p.cuts.count, 1, "sound is not a base cut")
        try p.setAudioLook(audioID: id, volume: 5, fadeIn: 50, fadeOut: 1)
        XCTAssertEqual(p.audioList[0].volume, 2, "clamped")
        XCTAssertEqual(p.audioList[0].fadeIn, 3, "fades are limited")
        try p.moveAudio(audioID: id, toTimeline: t(10))
        try p.trimAudioEdge(audioID: id, edge: .start, bySeconds: 5, sourceDuration: t(20))
        XCTAssertEqual(p.audioList[0].timelineStart.seconds, 15, accuracy: 1e-9, "what stays keeps its place")
        try p.trimAudioEdge(audioID: id, edge: .end, bySeconds: -3, sourceDuration: t(20))
        XCTAssertEqual(p.audioList[0].timelineEnd.seconds, 15 + 12, accuracy: 1e-9)
        let back = try EditProject.decode(try p.jsonData())
        XCTAssertEqual(back.audioList, p.audioList)
        try p.removeAudio(audioID: id)
        XCTAssertNil(p.audioClips)
    }

    func testDetachingTheSoundOfACutMutesItAndPlacesTheSound() throws {
        var p = EditProject(name: "detach")
        p.addClip(clip("a", 10)); p.addClip(clip("b", 6))
        let id = try p.detachSound(cutID: p.cuts[1].id)
        XCTAssertTrue(p.cuts[1].isMuted)
        XCTAssertEqual(p.audioList.first?.id, id)
        XCTAssertEqual(p.audioList[0].timelineStart.seconds, 10, accuracy: 1e-9, "at the cut's place on the timeline")
        XCTAssertEqual(p.audioList[0].duration.seconds, 6, accuracy: 1e-9)
        p.removeClip(p.audioList[0].clipID!)
        XCTAssertNil(p.audioClips, "removing a video removes its sound")
    }

    func testPlanCarriesAudioAtOutputTimes() throws {
        var p = EditProject(name: "plan")
        p.addClip(clip("base", 20))
        try p.split(atTimeline: t(2), snap: { _, x in x })
        try p.setDeleted(true, cutID: p.cuts[0].id)                       // the first 2 s are closed up in the output
        try p.addAudio(AudioClip(fileName: "m.m4a", displayName: "m", start: RationalTime(t(1)), end: RationalTime(t(9)), timelineStart: RationalTime(t(6)), volume: 0.5, fadeOut: 1))
        let plan = try p.editPlan(sourceURL: { URL(fileURLWithPath: "/tmp/\($0.assetIdentifier).mov") })
        XCTAssertTrue(plan.audio.isEmpty, "a music file needs its location from the app")
        let withFile = try p.editPlan(source: { SourceRef(url: URL(fileURLWithPath: "/tmp/\($0.assetIdentifier).mov")) }, audioFile: { _ in SourceRef(url: URL(fileURLWithPath: "/tmp/m.m4a")) })
        XCTAssertEqual(withFile.audio.count, 1)
        XCTAssertEqual(withFile.audio[0].outputStart.seconds, 4, accuracy: 1e-9, "6 s on the full timeline is 4 s in the output")
        XCTAssertEqual(withFile.audio[0].volume, 0.5)
        XCTAssertEqual(withFile.audio[0].fadeOut, 1)
    }
}

final class LanesTests: XCTestCase {
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    func clip(_ name: String, _ seconds: Int64) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: seconds * 600, timescale: 600))
    }

    func testThreeOverlayLanesThenFull() throws {
        var p = EditProject(name: "lanes")
        p.addClip(clip("base", 30))
        var ids: [UUID] = []
        for n in 0..<3 { ids.append(try p.addOverlay(clip("o\(n)", 10), atTimeline: t(5))) }
        XCTAssertEqual(p.overlayList.map(\.lane), [0, 1, 2], "each overlapping overlay takes the next lane")
        XCTAssertThrowsError(try p.addOverlay(clip("o3", 10), atTimeline: t(8)), "a fourth does not fit")
        XCTAssertNoThrow(try p.addOverlay(clip("o4", 5), atTimeline: t(20)), "after the others it does")
        // moving onto a taken lane goes to a free one
        try p.removeOverlay(overlayID: ids[0])
        XCTAssertNoThrow(try p.moveOverlay(overlayID: ids[1], toTimeline: t(6)))
        XCTAssertEqual(p.overlayList.first { $0.id == ids[1] }?.lane, 1, "stays in its lane when it fits")
    }

    func testThreeSoundLanesAndOneSubtitleLane() throws {
        var p = EditProject(name: "bottom")
        p.addClip(clip("base", 30))
        func sound(_ at: Double) -> AudioClip { AudioClip(fileName: "m.m4a", displayName: "m", start: RationalTime(.zero), end: RationalTime(t(10)), timelineStart: RationalTime(t(at))) }
        try p.addAudio(sound(0)); try p.addAudio(sound(2)); try p.addAudio(sound(3))
        XCTAssertEqual(p.audioList.map(\.lane), [0, 1, 2], "three sound lanes since format 7 (music, a video's sound, an effect)")
        XCTAssertThrowsError(try p.addAudio(sound(4)), "only three sounds can overlap")
        _ = try p.addSubtitle(text: "one", atTimeline: t(5), length: t(2))
        XCTAssertThrowsError(try p.addSubtitle(text: "two", atTimeline: t(6), length: t(2)), "one subtitle lane: no overlap")
        XCTAssertNoThrow(try p.addSubtitle(text: "two", atTimeline: t(7), length: t(2)))
    }

    func testSubtitleStaysWhereItIs() throws {
        var p = EditProject(name: "stay")
        p.addClip(clip("a", 10)); p.addClip(clip("b", 10))
        _ = try p.addSubtitle(text: "hi", atTimeline: t(12), length: t(2))
        XCTAssertEqual(p.resolvedSubtitles().first?.start.seconds ?? -1, 12, accuracy: 1e-9)
        // a gap before it, a reorder, even deleting the footage under it: subtitles are never pushed
        _ = try p.insertGap(atTimeline: t(10), length: t(3), snap: { _, x in x })
        XCTAssertEqual(p.resolvedSubtitles().first?.start.seconds ?? -1, 12, accuracy: 1e-9)
        try p.moveClipCuts(clipID: p.clips[1].id, before: p.clips[0].id)
        XCTAssertEqual(p.resolvedSubtitles().first?.start.seconds ?? -1, 12, accuracy: 1e-9)
    }

    func testSRTUsesTheOutputTimeline() throws {
        var p = EditProject(name: "srt")
        p.addClip(clip("a", 10))
        try p.split(atTimeline: t(2), snap: { _, x in x })
        try p.setDeleted(true, cutID: p.cuts[0].id)                                      // 2 s closed up
        _ = try p.addSubtitle(text: "Hello", atTimeline: t(5), length: t(2))
        XCTAssertEqual(p.srt(), "1\n00:00:03,000 --> 00:00:05,000\nHello\n")
    }

    func testSplitOverlayAudioSubtitleAtThePlayhead() throws {
        var p = EditProject(name: "split")
        p.addClip(clip("base", 30))
        let o = try p.addOverlay(clip("top", 10), atTimeline: t(4))
        let a = try p.addAudio(AudioClip(fileName: "m.m4a", displayName: "m", start: RationalTime(.zero), end: RationalTime(t(10)), timelineStart: RationalTime(t(4)), fadeIn: 1, fadeOut: 1))
        let s = try p.addSubtitle(text: "x", atTimeline: t(4), length: t(4))
        let under = p.layersUnder(timeline: t(6))
        XCTAssertEqual(under.overlays, [o]); XCTAssertEqual(under.audio, [a]); XCTAssertEqual(under.subtitles, [s])
        try p.splitOverlay(overlayID: o, atTimeline: t(6)); try p.splitAudio(audioID: a, atTimeline: t(6)); try p.splitSubtitle(id: s, atTimeline: t(6))
        XCTAssertEqual(p.overlayList.count, 2); XCTAssertEqual(p.audioList.count, 2); XCTAssertEqual(p.subtitleList.count, 2)
        XCTAssertEqual(p.overlayList[1].start.seconds, 2, accuracy: 1e-9, "the second half continues the picture")
        XCTAssertEqual(p.overlayList[1].timelineStart.seconds, 6, accuracy: 1e-9)
        XCTAssertEqual(p.audioList[0].fadeOut, 0); XCTAssertEqual(p.audioList[1].fadeIn, 0)
        XCTAssertEqual(p.extendedDuration.seconds, 30, accuracy: 1e-9)
    }

    /// FINALiER's split: the words are cut where the time is cut (same fraction), or where the person puts the cut.
    func testSplittingASubtitleCutsItsWords() throws {
        var p = EditProject(name: "split text")
        p.addClip(clip("base", 30))
        let s = try p.addSubtitle(text: "안녕하세요 반갑습니다", atTimeline: t(0), length: t(4))   // 11 characters
        XCTAssertEqual(p.subtitleTextSplitIndex(id: s, atTimeline: t(2)), 6)                       // half way: 5.5 -> 6
        let halves = try p.splitSubtitle(id: s, atTimeline: t(2))
        let texts = p.resolvedSubtitles().map(\.segment.text)
        XCTAssertEqual(texts, ["안녕하세요", "반갑습니다"], "the space at the cut is dropped")
        XCTAssertEqual(p.resolvedSubtitles().first { $0.id == halves.right }!.start.seconds, 2, accuracy: 1e-9)
        // a cut chosen by hand
        let r = try p.splitSubtitle(id: halves.right, atTimeline: t(3), textAt: 2)
        XCTAssertEqual(p.subtitleList.first { $0.id == r.left }?.text, "반갑")
        XCTAssertEqual(p.subtitleList.first { $0.id == r.right }?.text, "습니다")
        XCTAssertThrowsError(try p.splitSubtitle(id: r.right, atTimeline: t(3.05)), "each half keeps a tenth of a second")
    }

    func testNeighbouringSubtitlesAndSoundsTradePlaces() throws {
        var p = EditProject(name: "swap")
        p.addClip(clip("base", 30))
        let a = try p.addSubtitle(text: "A", atTimeline: t(1), length: t(2))      // 1-3
        let b = try p.addSubtitle(text: "B", atTimeline: t(4), length: t(3))      // 4-7
        let c = try p.addSubtitle(text: "C", atTimeline: t(8), length: t(1))      // 8-9
        try p.swapSubtitles(a, b)
        var order = p.resolvedSubtitles().map { "\($0.segment.text)\($0.start.seconds)-\($0.end.seconds)" }
        XCTAssertEqual(order, ["B1.0-4.0", "A5.0-7.0", "C8.0-9.0"], "B starts where A started, A ends where B ended")
        XCTAssertThrowsError(try p.swapSubtitles(b, c), "A sits between B and C: only neighbours trade places")
        try p.swapSubtitles(c, a)
        order = p.resolvedSubtitles().map { "\($0.segment.text)\($0.start.seconds)-\($0.end.seconds)" }
        XCTAssertEqual(order, ["B1.0-4.0", "C5.0-6.0", "A7.0-9.0"])

        let m1 = try p.addAudio(AudioClip(fileName: "1.m4a", displayName: "1", start: RationalTime(.zero), end: RationalTime(t(5)), timelineStart: RationalTime(t(0))))
        let m2 = try p.addAudio(AudioClip(fileName: "2.m4a", displayName: "2", start: RationalTime(.zero), end: RationalTime(t(2)), timelineStart: RationalTime(t(6))))
        try p.swapAudio(m1, m2)
        XCTAssertEqual(p.audioList.first { $0.id == m2 }!.timelineStart.seconds, 0, accuracy: 1e-9)
        XCTAssertEqual(p.audioList.first { $0.id == m1 }!.timelineStart.seconds, 3, accuracy: 1e-9, "1 now ends at 8 s, where 2 ended")
    }

    func testExtendedDurationReachesPastTheBase() throws {
        var p = EditProject(name: "extend")
        p.addClip(clip("base", 10))
        try p.addAudio(AudioClip(fileName: "m.m4a", displayName: "m", start: RationalTime(.zero), end: RationalTime(t(20)), timelineStart: RationalTime(t(5))))
        XCTAssertEqual(p.timelineDuration.seconds, 10, accuracy: 1e-9)
        XCTAssertEqual(p.extendedDuration.seconds, 25, accuracy: 1e-9)
        XCTAssertTrue(p.snapPoints().contains { abs($0 - 25) < 1e-9 })
    }

    func testADraggedPieceDoesNotStickToItsOwnOldEnd() throws {
        var p = EditProject(name: "own end")
        p.addClip(clip("base", 10))
        let s = try p.addSubtitle(text: "late", atTimeline: t(11), length: t(3))   // 11-14, past the base
        XCTAssertTrue(p.snapPoints().contains { abs($0 - 14) < 1e-9 })
        XCTAssertFalse(p.snapPoints(excluding: s).contains { abs($0 - 14) < 1e-9 }, "its own end is where it started, not a place to stick to")
        XCTAssertTrue(p.snapPoints(excluding: s).contains { abs($0 - 10) < 1e-9 }, "the base's end still is")
    }

    func testOlderOverlayJSONWithoutLaneDecodes() throws {
        var p = EditProject(name: "old")
        p.addClip(clip("base", 10))
        try p.addOverlay(clip("top", 4), atTimeline: t(1))
        var object = try JSONSerialization.jsonObject(with: try p.jsonData()) as! [String: Any]
        var overlays = object["overlays"] as! [[String: Any]]
        overlays[0].removeValue(forKey: "lane"); var style = overlays[0]["style"] as! [String: Any]; style.removeValue(forKey: "stretchX"); overlays[0]["style"] = style
        object["overlays"] = overlays
        let back = try EditProject.decode(try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(back.overlayList[0].lane, 0)
        XCTAssertEqual(back.overlayList[0].style.stretchX, 1)
    }
}

final class AllRenderedTests: XCTestCase {
    /// An overlay that covers the whole picture leaves only rendered clips: they must still count as the footage
    /// (the export failed with "nothing to export").
    func testRenderedOnlyPlanHasSources() {
        let url = URL(fileURLWithPath: "/tmp/x.mov")
        let seg = CutSegment(source: SourceRef(url: url), start: RationalTime(value: 0, timescale: 600), end: RationalTime(value: 600, timescale: 600), prerendered: true)
        XCTAssertEqual(EditPlan(segments: [seg]).originalSources.count, 1)
    }
}

final class SubtitleFittingTests: XCTestCase {
    func project() -> EditProject {
        let clip = ClipRef(assetIdentifier: "a", filename: "a", creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: 6000, timescale: 600))
        var p = EditProject(name: "t"); p.clips = [clip]; return p
    }
    func testFitsFreeSpaceAndStaysPut() throws {
        var p = project()
        _ = try p.addSubtitleFitting(text: "b", atTimeline: CMTime(seconds: 5, preferredTimescale: 600))
        let a = try p.addSubtitleFitting(text: "a", atTimeline: CMTime(seconds: 3, preferredTimescale: 600))
        XCTAssertEqual(p.resolvedSubtitles().first { $0.id == a }!.end.seconds, 5, accuracy: 0.01)         // stops at the next subtitle
        XCTAssertThrowsError(try p.addSubtitleFitting(text: "x", atTimeline: CMTime(seconds: 4, preferredTimescale: 600)))
    }
    func testSRTImport() {
        var p = project()
        let r = p.importSRT("1\n00:00:01,000 --> 00:00:02,500\nhello\n\n2\n00:00:02,000 --> 00:00:03,000\noverlap\n\n3\n00:00:04,000 --> 00:00:05,000\nlast\nline\n")
        XCTAssertEqual(r.added, 2); XCTAssertEqual(r.skipped, 1)
    }

    private func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
    private func edited() throws -> EditProject {
        let clip = ClipRef(assetIdentifier: "a", filename: "a", creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: 6000, timescale: 600))
        var p = EditProject(name: "t"); p.addClip(clip)
        try p.split(atTimeline: s(2), snap: { _, t in t }); try p.split(atTimeline: s(4), snap: { _, t in t })
        try p.setDeleted(true, cutID: p.cuts[1].id)                       // 0-2 kept, 2-4 deleted, 4-10 kept
        return p
    }

    /// SRT times are times in the exported video; with 2 s deleted at 2-4 s, 00:00:03 is 5 s on the timeline.
    func testSRTTimesAreOutputTimes() throws {
        var p = try edited()
        XCTAssertEqual(p.timelineTime(forKept: s(1)).seconds, 1, accuracy: 1e-6)
        XCTAssertEqual(p.timelineTime(forKept: s(3)).seconds, 5, accuracy: 1e-6)
        XCTAssertEqual(p.timelineTime(forSRT: s(9)).seconds, 11, accuracy: 1e-6, "past the end the time runs on")
        let r = p.importSRT("1\n00:00:03,000 --> 00:00:04,000\nafter the cut\n")
        XCTAssertEqual(r.added, 1)
        XCTAssertEqual(p.resolvedSubtitles()[0].start.seconds, 5, accuracy: 1e-3)
        // what srt() writes comes back where it was
        let written = p.srt()
        var again = try edited()
        again.importSRT(written)
        XCTAssertEqual(again.resolvedSubtitles().map { $0.start.seconds }, p.resolvedSubtitles().map { $0.start.seconds })
        XCTAssertEqual(again.srt(), written)
    }

    func testSRTImportCanReplaceTheSubtitlesItRunsInto() throws {
        var p = try edited()
        _ = try p.addSubtitle(text: "old", atTimeline: s(0.5), length: s(1))       // 0.5-1.5
        _ = try p.addSubtitle(text: "stays", atTimeline: s(7), length: s(1))       // 7-8, output 5-6
        let file = "1\n00:00:01,000 --> 00:00:02,000\nnew\n"
        XCTAssertEqual(p.srtOverlapCount(file), 1)
        var kept = p
        XCTAssertEqual(kept.importSRT(file, overlap: .keepExisting).skipped, 1)
        XCTAssertEqual(kept.subtitleList.map(\.text).sorted(), ["old", "stays"])
        let r = p.importSRT(file, overlap: .replaceExisting)
        XCTAssertEqual(r.added, 1); XCTAssertEqual(r.replaced, 1)
        XCTAssertEqual(p.subtitleList.map(\.text).sorted(), ["new", "stays"])
    }

    func testSRTFormattingBecomesTheSubtitlesLook() throws {
        let file = """
        1
        00:00:01,000 --> 00:00:02,000
        <b>굵게</b> 그리고 <i>기울임</i>

        2
        00:00:03,000 --> 00:00:04,000
        <font color="#ff8800">주황</font> <u>밑줄</u>

        3
        00:00:05,000 --> 00:00:06,000
        {\\an8}{\\i1}위쪽{\\i0} a < b > c

        4
        00:00:07,000 --> 00:00:08,000
        <font color=red>plain</font>
        """
        let cues = EditProject.parseSRTCues(file)
        XCTAssertEqual(cues.map(\.text), ["굵게 그리고 기울임", "주황 밑줄", "위쪽 a < b > c", "plain"])
        XCTAssertEqual(cues.map(\.bold), [true, false, false, false])
        XCTAssertEqual(cues.map(\.italic), [true, false, true, false])
        XCTAssertEqual(cues.map(\.color), [nil, "#FF8800", nil, "#FF0000"])

        var p = SubtitleFittingTests().project()
        p.importSRT(file)
        let styles = p.resolvedSubtitles().map { p.subtitleStyle(for: $0.segment) }
        XCTAssertEqual(styles.map(\.bold), [true, false, false, false])
        XCTAssertEqual(styles.map(\.italic), [true, false, true, false])
        XCTAssertEqual(styles.map(\.color), [nil, "#FF8800", nil, "#FF0000"])
        XCTAssertEqual(styles[1].rgb.red, 1, accuracy: 1e-9); XCTAssertEqual(styles[1].rgb.green, 0x88 / 255.0, accuracy: 1e-9)
        // the look survives saving
        let again = try JSONDecoder().decode(SubtitleStyle.self, from: JSONEncoder().encode(styles[1]))
        XCTAssertEqual(again, styles[1])
        // a burned-in picture draws with it
        XCTAssertNotNil(SubtitleBurn.image(text: "주황", style: styles[1], size: CGSize(width: 320, height: 180)))
        XCTAssertNotNil(SubtitleBurn.image(text: "위쪽", style: styles[2], size: CGSize(width: 320, height: 180)))
    }

    func testSRTFilesInKoreanCodePageAreRead() throws {
        let text = "1\n00:00:01,000 --> 00:00:02,000\n안녕하세요\n"
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0422)))
        let data = try XCTUnwrap(text.data(using: cp949))
        XCTAssertNil(String(data: data, encoding: .utf8), "the fixture really is not UTF-8")
        XCTAssertEqual(EditProject.decodeSRT(data), text)
        XCTAssertEqual(EditProject.decodeSRT(Data(text.utf8)), text)
        XCTAssertEqual(EditProject.decodeSRT(try XCTUnwrap(text.data(using: .utf16))), text, "UTF-16 with its byte-order mark")
        XCTAssertEqual(EditProject.parseSRT(EditProject.decodeSRT(data)!).first?.text, "안녕하세요")
    }
}

final class CropTests: XCTestCase {
    func testCropRectangleThroughRotation() {
        // a 1080x1920 stored picture shown rotated by 90 degrees: cropping 25% of the left side as seen cuts the stored picture's top
        let rotate = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1920, ty: 0)
        let rect = JoinLayout.cropRectangle(naturalSize: CGSize(width: 1920, height: 1080), preferredTransform: rotate, style: OverlayStyle(cropLeft: 0.25))
        XCTAssertNotNil(rect)
        XCTAssertNil(JoinLayout.cropRectangle(naturalSize: CGSize(width: 100, height: 100), preferredTransform: .identity, style: OverlayStyle()))
        let plain = JoinLayout.cropRectangle(naturalSize: CGSize(width: 100, height: 100), preferredTransform: .identity, style: OverlayStyle(cropLeft: 0.2, cropTop: 0.1))!
        XCTAssertEqual(plain.minX, 20, accuracy: 0.01); XCTAssertEqual(plain.minY, 10, accuracy: 0.01); XCTAssertEqual(plain.width, 80, accuracy: 0.01)
    }
}

final class SubtitleClampTests: XCTestCase {
    /// Subtitles from an SRT touch each other at 1/1000 s times; every small drag of either end must be accepted.
    func testTouchingSubtitlesAtMillisecondTimesCanBeTrimmed() throws {
        func ms(_ v: Int64) -> CMTime { CMTime(value: v, timescale: 1000) }
        for shift in Int64(0)..<7 {
            var p = EditProject(name: "ms")
            let a = try p.addSubtitle(text: "a", atTimeline: ms(1001 + shift), length: ms(2000))
            let b = try p.addSubtitle(text: "b", atTimeline: ms(3001 + shift), length: ms(2000))
            for step in 1...40 {
                let d = Double(step) * 0.0317
                var q = p
                XCTAssertNoThrow(try q.trimSubtitleEdge(id: a, edge: .start, bySeconds: d), "start \(shift) \(d)")
                XCTAssertEqual(q.resolvedSubtitles()[0].end, ms(3001 + shift), "the end stays")
                XCTAssertNoThrow(try q.trimSubtitleEdge(id: a, edge: .end, bySeconds: d), "grow \(shift) \(d)")
                XCTAssertNoThrow(try q.trimSubtitleEdge(id: b, edge: .start, bySeconds: -d), "back \(shift) \(d)")
                XCTAssertNoThrow(try q.trimSubtitleEdge(id: a, edge: .end, bySeconds: -d / 2), "shrink \(shift) \(d)")
                XCTAssertNoThrow(try q.trimSubtitleEdge(id: a, edge: .end, bySeconds: 5), "to the next \(shift) \(d)")
                XCTAssertLessThanOrEqual(q.resolvedSubtitles()[0].end, q.resolvedSubtitles()[1].start)
            }
        }
    }

    /// Pulling the start of an overlay or a sound past the beginning of the timeline stops there; the rest does not move.
    func testAStartPulledPastTheTimelinesBeginningStopsThere() throws {
        func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
        var p = EditProject(name: "zero")
        let id = try p.addAudio(AudioClip(fileName: "m.m4a", displayName: "m", start: RationalTime(t(5)), end: RationalTime(t(9)), timelineStart: RationalTime(t(1)), kind: .music))
        try p.trimAudioEdge(audioID: id, edge: .start, bySeconds: -3, sourceDuration: t(20))
        XCTAssertEqual(p.audioList[0].timelineStart.seconds, 0, accuracy: 0.002)
        XCTAssertEqual(p.audioList[0].timelineEnd.seconds, 5, accuracy: 0.002)
    }

    func testTrimAndMoveStopAtNeighbours() throws {
        var p = EditProject(name: "c")
        func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
        let a = try p.addSubtitle(text: "a", atTimeline: t(1), length: t(2))
        let b = try p.addSubtitle(text: "b", atTimeline: t(5), length: t(2))
        try p.trimSubtitleEdge(id: b, edge: .start, bySeconds: -10)                        // pulled far left: stops at a's end (3 s)
        XCTAssertEqual(p.resolvedSubtitles().first { $0.id == b }!.start.seconds, 3, accuracy: 0.01)
        try p.trimSubtitleEdge(id: a, edge: .end, bySeconds: 10)                            // b already touches: a can't grow
        XCTAssertEqual(p.resolvedSubtitles().first { $0.id == a }!.end.seconds, 3, accuracy: 0.01)
        try p.moveSubtitle(id: b, toTimeline: t(2))                                          // pushed into a: stops at its end
        XCTAssertEqual(p.resolvedSubtitles().first { $0.id == b }!.start.seconds, 3, accuracy: 0.01)
    }
}

extension TracksTests {
    func testGapAndDissolveDoNotRepeatTheLayerOrRestoreDeletedSound() throws {
        var p = try legacyProject()
        p.cuts[0].gapBefore = rt(1)
        let whole = CMTimeRange(start: .zero, end: p.timelineDuration)
        let pieces = p.keptPieces(ofTimeline: whole)
        XCTAssertEqual(pieces.map { [$0.timeline.start.seconds, $0.timeline.end.seconds, $0.outputStart.seconds] },
                       [[1, 4, 1], [7, 16.5, 4]])
        XCTAssertTrue(p.keptPieces(ofTimeline: CMTimeRange(start: t(6.5), end: t(7))).isEmpty)
        XCTAssertEqual(EditProject.PlaybackIndex(p).timelineTime(forKept: t(4)), t(7))

        try p.restoreScenes([p.cuts[1].id])
        let restored = p.keptPieces(ofTimeline: whole)
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.timeline.duration, t(15.5))
    }

    func testCutJoinKeepsOuterFadesAndRefusesAGapOrInnerFade() throws {
        var p = try gapProject()
        try p.setFades(fadeIn: 1, fadeOut: 2, cutID: p.cuts[0].id)
        let id = try p.insertGap(atTimeline: t(4), length: t(1), snap: snap)
        XCTAssertEqual(p.cuts.map(\.fadeIn), [1, 0])
        XCTAssertEqual(p.cuts.map(\.fadeOut), [0, 2])
        XCTAssertFalse(p.canJoin(boundary: 0))
        XCTAssertThrowsError(try p.joinWithNext(cutID: p.cuts[0].id))
        try p.removeGap(beforeCutID: id)
        p.cuts[1].fadeIn = 1
        XCTAssertFalse(p.canJoin(boundary: 0))
        p.cuts[1].fadeIn = 0
        try p.joinWithNext(cutID: p.cuts[0].id)
        XCTAssertEqual(p.cuts.count, 1)
        XCTAssertEqual(p.cuts[0].fadeIn, 1)
        XCTAssertEqual(p.cuts[0].fadeOut, 2)
    }

    func testIndexedGapsKeepEveryEmptyStretchAndSkipRunsAtExactBoundaries() throws {
        var p = EditProject(name: "many")
        for i in 0..<300 {
            p.addClip(clip(String(i), 1))
            p.cuts[i].isDeleted = i % 3 != 0
            if i % 3 == 0 { p.cuts[i].gapBefore = rt(1) }
        }
        let index = EditProject.PlaybackIndex(p)
        for i in 0..<100 {
            let output = Double(i * 2)
            let timeline = Double(i * 4)
            XCTAssertEqual(index.timelineTime(forKept: t(output)), t(timeline))
            XCTAssertEqual(index.timelineTime(forKept: t(output + 0.5)), t(timeline + 0.5))
            XCTAssertEqual(index.timelineTime(forKept: t(output + 2)), t(timeline + 4))
        }
        XCTAssertEqual(p.keptDuration, t(200))
        let plan = try p.editPlan(sourceURL: { _ in URL(fileURLWithPath: "/synthetic.mov") })
        XCTAssertEqual(plan.segments.count, 200)
        XCTAssertEqual(plan.segments.filter(\.filler).count, 100)
    }

    func testUndoRejectsChangedLayersAndInvalidSourceBounds() throws {
        let prior = try gapProject()
        var current = prior
        try current.setDeleted(true, cutID: current.cuts[0].id)
        let data = try current.jsonData()
        let history = try XCTUnwrap(CutHistory.encode(for: current, savedData: data, undo: [prior], redo: []))
        var changed = current
        try changed.addSubtitle(text: "caption", atTimeline: t(2), length: t(1))
        XCTAssertNil(CutHistory.restore(history, for: changed, savedData: data))

        var invalid = prior
        invalid.cuts[0].end = rt(11)
        let damaged = try XCTUnwrap(CutHistory.encode(for: current, savedData: data, undo: [invalid], redo: []))
        XCTAssertNil(CutHistory.restore(damaged, for: current, savedData: data))
    }

    func testDecodeRejectsUnrepresentableSpeedAndInvalidTimelapse() throws {
        var p = try gapProject()
        p.cuts[0].speed = 1e16
        XCTAssertThrowsError(try EditProject.decode(p.jsonData()))
        p.cuts[0].speed = 1
        p.cuts[0].timelapse = Timelapse(seconds: 1, fps: 30)
        p.cuts[0].timelapse?.interval.value = 0
        XCTAssertThrowsError(try EditProject.decode(p.jsonData()))
    }
}
