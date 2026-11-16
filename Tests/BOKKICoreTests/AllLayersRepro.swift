import XCTest
import CoreMedia
@testable import BOKKICore

/// The app's export path with every kind of layer at once: a burned-in subtitle, an overlay (PiP) and a music track.
final class AllLayersRepro: XCTestCase {
    /// The three clips the repro needs are tracked in the repo (`Tests/Fixtures/clips/`); this puts them where the
    /// test expects them, so a clean checkout runs it instead of failing on a missing file.
    private func fixtureDir() throws -> String {
        let d = "/tmp/bokki-full/"
        let fm = FileManager.default
        let needed = ["A1.mov", "A2.mov", "B.mov"]
        if needed.allSatisfy({ fm.fileExists(atPath: d + $0) }) { return d }
        // …/Tests/BOKKICoreTests/AllLayersRepro.swift → the repo root
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try fm.createDirectory(atPath: d, withIntermediateDirectories: true)
        for name in needed where !fm.fileExists(atPath: d + name) {
            let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
            guard fm.fileExists(atPath: from.path) else {
                throw XCTSkip("missing clip \(from.path) — the repro needs A1.mov, A2.mov and B.mov")
            }
            try fm.copyItem(at: from, to: URL(fileURLWithPath: d + name))
        }
        return d
    }

    func testAllLayersExport() async throws {
        let d = try fixtureDir()
        func r(_ s: Double) -> RationalTime { RationalTime(value: Int64(s * 600), timescale: 600) }
        let base = SourceRef(url: URL(fileURLWithPath: d + "A1.mov")), top = SourceRef(url: URL(fileURLWithPath: d + "A2.mov")), music = SourceRef(url: URL(fileURLWithPath: d + "B.mov"))
        for (name, overlays, audio, cues) in [
            ("subtitle", [OverlaySegment](), [AudioSegment](), [SubtitleCue(start: r(2), end: r(5), text: "자막 테스트 subtitle")]),
            ("pip", [OverlaySegment(source: top, start: r(0), end: r(4), outputStart: r(3), style: OverlayStyle(), volume: 0)], [], []),
            ("music", [], [AudioSegment(source: music, start: r(0), end: r(8), outputStart: r(1), volume: 0.6, fadeIn: 0.2, fadeOut: 0.2)], []),
            ("all", [OverlaySegment(source: top, start: r(0), end: r(4), outputStart: r(3), style: OverlayStyle(), volume: 0)],
                    [AudioSegment(source: music, start: r(0), end: r(8), outputStart: r(1), volume: 0.6, fadeIn: 0.2, fadeOut: 0.2)],
                    [SubtitleCue(start: r(2), end: r(5), text: "자막 테스트 subtitle")]),
            // a subtitle inside a PiP's window, and a PiP inside a subtitle's
            ("sub-in-pip", [OverlaySegment(source: top, start: r(0), end: r(6), outputStart: r(2), style: OverlayStyle(), volume: 0)], [],
                    [SubtitleCue(start: r(3), end: r(4), text: "inside")]),
            ("pip-in-sub", [OverlaySegment(source: top, start: r(0), end: r(1), outputStart: r(4), style: OverlayStyle(), volume: 0)], [],
                    [SubtitleCue(start: r(2), end: r(8), text: "around")]),
            // two PiPs on different lanes that overlap, plus a subtitle across both
            ("two-pips", [OverlaySegment(source: top, start: r(0), end: r(4), outputStart: r(1), style: OverlayStyle(), volume: 0),
                          OverlaySegment(source: music, start: r(0), end: r(4), outputStart: r(3), style: OverlayStyle(opacity: 1, scale: 0.3, centerX: 0.25, centerY: 0.25), volume: 0, lane: 1)], [],
                    [SubtitleCue(start: r(2), end: r(6), text: "across")]),
        ] {
            var plan = EditPlan(segments: [CutSegment(source: base, start: r(0), end: r(12))], overlays: overlays, audio: audio, subtitles: cues, subtitleStyle: .default)
            plan = try await plan.snappedToFrames()
            let prepared = try await DissolvePlan.prepare(plan, burnSubtitles: !cues.isEmpty)
            defer { prepared.cleanup() }
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("all-\(name)-\(UUID()).mov")
            let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: ExportOptions(conformJoins: true), progress: { _ in }, verifyProgress: { _ in })
            XCTAssertTrue(report.ok, "\(name): " + report.failures.joined(separator: " | "))
            if !prepared.plan.audio.isEmpty {
                let mixed = FileManager.default.temporaryDirectory.appendingPathComponent("allmix-\(name)-\(UUID()).mov")
                let mix = try await AudioMix.apply(exported: out, audio: prepared.plan.audio, to: mixed)
                XCTAssertTrue(mix.mixed, "\(name): the layer had sound, so something must be mixed")
                let report = try await AudioMix.verify(original: out, mixed: mixed, audio: prepared.plan.audio)
                XCTAssertTrue(report.ok, "\(name) mix: " + report.failures.joined(separator: " | "))
            }
            print("OK \(name): \(prepared.plan.segments.count) segments, notes \(prepared.notes)")
        }
    }
}
