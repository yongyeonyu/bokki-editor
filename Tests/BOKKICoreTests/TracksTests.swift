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
        p.cuts[1].timelineStart = rt(7)                                    // 3 s of gap after the first cut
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
        p.cuts[1].timelineStart = rt(2)                                    // b lies over a from 2 s to 7 s
        XCTAssertEqual(p.placements()[1].trackID, v2.id)
        XCTAssertTrue(p.overlappingCuts().isEmpty, "different tracks")
        XCTAssertEqual(p.placedDuration.seconds, 10, accuracy: 1e-9)
        p.cuts[1].trackID = nil                                            // same track now
        XCTAssertEqual(p.overlappingCuts().count, 1)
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
        p.cuts[1].timelineStart = rt(2.5)
        let back = try EditProject.decode(try p.jsonData())
        XCTAssertEqual(back.version, 6)
        XCTAssertEqual(back.tracks, [v2])
        XCTAssertEqual(back.cuts[1].trackID, v2.id)
        XCTAssertEqual(back.cuts[1].timelineStart?.seconds ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertNil(back.cuts[0].trackID)

        // a project written before tracks existed (no tracks, no placement keys) opens with the defaults
        var old = try JSONSerialization.jsonObject(with: try p.jsonData()) as! [String: Any]
        old["version"] = 5; old.removeValue(forKey: "tracks")
        old["cuts"] = (old["cuts"] as! [[String: Any]]).map { var c = $0; c.removeValue(forKey: "trackID"); c.removeValue(forKey: "timelineStart"); return c }
        let loaded = try EditProject.decode(try JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(loaded.tracks)
        XCTAssertTrue(loaded.cuts.allSatisfy { $0.trackID == nil && $0.timelineStart == nil })
        XCTAssertEqual(loaded.placements().map(\.trackID), [Track.defaultVideoID, Track.defaultVideoID])
    }
}
