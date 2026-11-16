import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// MP4 is what a TV plays, so the export can write it. It is written by the export itself, not by re-wrapping a
/// finished MOV, and the last test here is why: `Remuxer` on a cut file (one with an edit list) moved a sound packet
/// by 23 ms. The export path is held to the same check as MOV: `CutVerifier` reads the MP4 that would be saved.
final class MP4OutputTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        // …/Tests/BOKKICoreTests/MP4OutputTests.swift → the repo root
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("missing clip \(url.path) — this test needs A1.mov and A2.mov")
        }
        return url
    }

    private func temp(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mp4-output-\(UUID().uuidString).\(ext)")
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }

    private func assertExportsVerifiedAsMP4(_ plan: EditPlan, file: StaticString = #filePath, line: UInt = #line) async throws {
        let out = temp("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: out, container: .mp4, options: ExportOptions(),
                                                                  progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, "the MP4 export must verify like the MOV one:\n" + report.details.joined(separator: "\n"), file: file, line: line)
        let asset = AVURLAsset(url: out)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1, "one picture track", file: file, line: line)
        XCTAssertFalse(audio.isEmpty, "the sound is in the MP4", file: file, line: line)
        // An MP4 (ISO) file says so in its first box; a QuickTime file says "qt  ".
        let head = try FileHandle(forReadingFrom: out).read(upToCount: 12) ?? Data()
        XCTAssertEqual(String(data: head.subdata(in: 4..<8), encoding: .ascii), "ftyp", file: file, line: line)
        XCTAssertNotEqual(String(data: head.subdata(in: 8..<12), encoding: .ascii), "qt  ", "the file is MP4, not QuickTime", file: file, line: line)
    }

    func testACutFromTheMiddleExportsVerifiedAsMP4() async throws {
        let base = try fixture("A1.mov")
        try await assertExportsVerifiedAsMP4(EditPlan(segments: [CutSegment(source: SourceRef(url: base), start: r(1), end: r(4))]))
    }

    func testTwoVideosJoinedExportVerifiedAsMP4() async throws {
        let a = try fixture("A1.mov"), b = try fixture("A2.mov")
        try await assertExportsVerifiedAsMP4(EditPlan(segments: [
            CutSegment(source: SourceRef(url: a), start: r(0.5), end: r(3)),
            CutSegment(source: SourceRef(url: b), start: r(1), end: r(4)),
        ]))
    }

    /// The route not taken, kept as a record: a whole camera file re-wraps exactly, which is all `Remuxer` is used for.
    func testAWholeCameraFileRewrapsAsMP4PacketForPacket() async throws {
        let movie = try fixture("A1.mov")
        let mp4 = temp("mp4")
        defer { try? FileManager.default.removeItem(at: mp4) }
        try await Remuxer.remux(source: movie, destination: mp4, container: .mp4) { _ in }
        let report = try await Verifier.verify(source: movie, destination: mp4) { _ in }
        XCTAssertTrue(report.ok, report.details.joined(separator: "\n"))
    }
}
