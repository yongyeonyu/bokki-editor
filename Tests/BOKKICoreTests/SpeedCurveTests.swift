import AVFoundation
import XCTest
@testable import BOKKICore

final class SpeedCurveTests: XCTestCase {
    func snap60(_ c: ClipRef, _ time: CMTime) -> CMTime {
        CMTime(value: Int64((time.seconds * 60).rounded()) * 10, timescale: 600)
    }
    func clip(_ name: String, seconds: Int64 = 10) -> ClipRef {
        ClipRef(assetIdentifier: "ID-\(name)", filename: "\(name).MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                duration: RationalTime(value: seconds * 600, timescale: 600))
    }

    func testTheCurvePassesThroughItsPointsOnALogScale() {
        let up = SpeedCurvePreset.speedUp.points                  // 0.5x → 4x
        XCTAssertEqual(SpeedCurve.value(up, at: 0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(SpeedCurve.value(up, at: 1), 4, accuracy: 1e-9)
        XCTAssertEqual(SpeedCurve.value(up, at: 0.5), sqrt(0.5 * 4), accuracy: 1e-9, "halfway on a log scale")
        XCTAssertEqual(SpeedCurve.value([SpeedPoint(0, 100), SpeedPoint(1, 0.01)], at: 0), Cut.speedRange.upperBound)
    }

    func testACurveBecomesFramedPiecesThatKeepTheFootageAndComeBackAsOne() throws {
        var p = EditProject(name: "t"); p.addClip(clip("a"))
        try p.split(atTimeline: CMTime(seconds: 4, preferredTimescale: 600), snap: snap60)
        let id = p.cuts[1].id
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        let first = try p.setSpeedCurve(SpeedCurvePreset.slowDown.points, cutID: id, snap: snap60)
        XCTAssertEqual(first, id, "the first piece keeps the cut's id")
        let run = p.speedGroupRange(ofCut: id)!
        XCTAssertEqual(run.count, 30, "6 s of footage in pieces of about 0.2 s")
        XCTAssertEqual(p.cuts[run.lowerBound].start.seconds, 4, accuracy: 1e-9)
        XCTAssertEqual(p.cuts[run.upperBound].end.seconds, 10, accuracy: 1e-9)
        for (a, b) in zip(p.cuts[run], p.cuts[run].dropFirst()) {
            XCTAssertEqual(a.end, b.start, "the pieces follow each other in the footage")
            XCTAssertEqual((a.end.seconds * 60).rounded(), a.end.seconds * 60, accuracy: 1e-6, "on frames")
            XCTAssertGreaterThanOrEqual(a.speed, b.speed, "slowing down")
        }
        XCTAssertEqual(p.cuts[run.lowerBound].speed, 4, accuracy: 0.6)
        XCTAssertEqual(p.cuts[run.upperBound].speed, 0.5, accuracy: 0.1)
        XCTAssertEqual(p.speedCurve(ofCut: p.cuts[run.upperBound].id), SpeedCurvePreset.slowDown.points, "any piece finds the curve")
        XCTAssertEqual(p.cuts[0].transitionOut, 0.5, "the cut before keeps its dissolve")

        // editing the curve again works from any piece and keeps the same footage
        try p.setSpeedCurve(SpeedCurvePreset.speedUp.points, cutID: p.cuts[run.upperBound].id, snap: snap60)
        XCTAssertEqual(p.speedGroupRange(ofCut: id)?.count, 30)
        XCTAssertLessThan(p.cuts[1].speed, p.cuts[30].speed)

        // taking it off joins the run back into one cut at the constant speed
        try p.setSpeedCurve(nil, constant: 2, cutID: p.cuts[10].id)
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertEqual(p.cuts[1].id, id)
        XCTAssertEqual(p.cuts[1].start.seconds, 4, accuracy: 1e-9)
        XCTAssertEqual(p.cuts[1].end.seconds, 10, accuracy: 1e-9)
        XCTAssertEqual(p.cuts[1].speed, 2)
        XCTAssertNil(p.cuts[1].speedGroup)
    }

    func testTheLastPieceKeepsTheDissolveAndTheFades() throws {
        var p = EditProject(name: "t"); p.addClip(clip("a")); p.addClip(clip("b"))
        let id = p.cuts[0].id
        try p.setTransition(0.5, afterCutID: id)
        p.cuts[0].fadeIn = 1; p.cuts[0].fadeOut = 2
        try p.setSpeedCurve(SpeedCurvePreset.montage.points, cutID: id, snap: snap60)
        let run = p.speedGroupRange(ofCut: id)!
        XCTAssertEqual(p.cuts[run.lowerBound].fadeIn, 1)
        XCTAssertEqual(p.cuts[run.upperBound].fadeOut, 2)
        XCTAssertEqual(p.cuts[run.upperBound].transitionOut, 0.5)
        XCTAssertTrue(p.cuts[run].dropLast().allSatisfy { $0.transitionOut == nil && $0.fadeOut == 0 })
        XCTAssertTrue(p.cuts[run].dropFirst().allSatisfy { $0.fadeIn == 0 })
    }

    func testTheRunSurvivesSavingAndLoading() throws {
        var p = EditProject(name: "t"); p.addClip(clip("a"))
        try p.setSpeedCurve(SpeedCurvePreset.hero.points, cutID: p.cuts[0].id, snap: snap60)
        let back = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.cuts.map(\.speedGroup), p.cuts.map(\.speedGroup))
        XCTAssertEqual(back.speedCurve(ofCut: back.cuts[3].id), SpeedCurvePreset.hero.points)
        XCTAssertEqual(back.timelineDuration, p.timelineDuration)
    }
}
