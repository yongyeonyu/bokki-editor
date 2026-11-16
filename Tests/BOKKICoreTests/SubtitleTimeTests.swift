import CoreMedia
import XCTest
@testable import BOKKICore

/// The subtitle time popup (start, end, length, "push the later ones too") and the split at the typing cursor.
final class SubtitleTimeTests: XCTestCase {
    private func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

    /// Three subtitles: 1–2, 3–4, 6–7.
    private func project() throws -> (EditProject, [UUID]) {
        var p = EditProject(name: "time")
        p.addClip(ClipRef(assetIdentifier: "a", filename: "a.MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                          duration: RationalTime(value: 6000, timescale: 600)))
        let a = try p.addSubtitle(text: "one", atTimeline: t(1), length: t(1))
        let b = try p.addSubtitle(text: "two", atTimeline: t(3), length: t(1))
        let c = try p.addSubtitle(text: "three", atTimeline: t(6), length: t(1))
        return (p, [a, b, c])
    }
    private func times(_ p: EditProject) -> [[Double]] { p.resolvedSubtitles().map { [$0.start.seconds, $0.end.seconds] } }

    func testEndStopsAtTheNextSubtitle() throws {
        var (p, ids) = try project()
        let got = try p.setSubtitleTime(id: ids[1], start: 3, end: 9)
        XCTAssertEqual(got.end, 6, accuracy: 1e-6)
        XCTAssertEqual(times(p), [[1, 2], [3, 6], [6, 7]])
    }

    func testStartStopsAtThePreviousSubtitle() throws {
        var (p, ids) = try project()
        try p.setSubtitleTime(id: ids[1], start: 0.5, end: 4)
        XCTAssertEqual(times(p), [[1, 2], [2, 4], [6, 7]])
    }

    func testPushingMovesEveryLaterSubtitle() throws {
        var (p, ids) = try project()
        try p.setSubtitleTime(id: ids[0], start: 1, end: 3.5, pushFollowing: true)    // end moves 1.5 s later
        XCTAssertEqual(times(p), [[1, 3.5], [4.5, 5.5], [7.5, 8.5]])
        try p.setSubtitleTime(id: ids[0], start: 1, end: 2, pushFollowing: true)      // and back
        XCTAssertEqual(times(p), [[1, 2], [3, 4], [6, 7]])
    }

    func testAtLeastAFifthOfASecondStays() throws {
        var (p, ids) = try project()
        try p.setSubtitleTime(id: ids[2], start: 6.5, end: 6.4)
        let last = p.resolvedSubtitles()[2]
        XCTAssertEqual(last.start.seconds, 6.5, accuracy: 1e-6)
        XCTAssertEqual(last.end.seconds, 6.7, accuracy: 1e-6)
    }

    func testSplitAtTheCursorCutsTimeAtTheSameFraction() throws {
        var (p, ids) = try project()
        try p.setSubtitleText(id: ids[2], text: "abcdefghij")                          // 10 characters over 6–7 s
        let at = try XCTUnwrap(p.subtitleSplitTime(id: ids[2], textAt: 3))
        XCTAssertEqual(at.seconds, 6.3, accuracy: 0.002)
        try p.splitSubtitle(id: ids[2], atTimeline: at, textAt: 3)
        XCTAssertEqual(p.resolvedSubtitles().suffix(2).map(\.segment.text), ["abc", "defghij"])
        XCTAssertEqual(p.subtitleSplitTime(id: ids[0], textAt: 0)?.seconds ?? 0, 1.1, accuracy: 0.002, "a tenth stays on each side")
    }
}
