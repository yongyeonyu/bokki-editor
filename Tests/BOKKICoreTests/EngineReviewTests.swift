import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// The engine review items fixed on 2026-11-16 (second round): cancelling reaches the render pumps, a cancelled or failed
/// render leaves no temporary files, and a cut's sound fade survives an overlay drawn over it.
final class EngineReviewTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-review/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        // …/Tests/BOKKICoreTests/EngineReviewTests.swift → the repo root
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }

    /// The engine's own intermediate files in the temporary folder.
    private func engineTempFiles() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        return Set(names.filter { $0.hasPrefix("bokki-") })
    }

    /// A long slow-motion render (12 s at 0.1x is two minutes of output) cancelled half a second in. Before, the pump ran on its
    /// GCD queue to the last frame and the export only noticed the cancellation afterwards.
    func testCancellingStopsTheRenderAndLeavesNoFiles() async throws {
        let clip = SourceRef(url: try fixture("A1.mov"))
        let plan = try await EditPlan(segments: [CutSegment(source: clip, start: r(0), end: r(12), speed: 0.1)]).snappedToFrames()
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-\(UUID().uuidString).mov")
        let before = engineTempFiles()

        let started = Date()
        let task = Task { try await CutExporter.export(plan: plan, destination: destination, progress: { _ in }) }
        try await Task.sleep(nanoseconds: 500_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled export must not finish")
        } catch is CancellationError {
        } catch {
            XCTFail("expected a cancellation, got \(error)")
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 4, "the render should stop soon after the cancel, not run to the end")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "no output for a cancelled export")
        XCTAssertEqual(engineTempFiles().subtracting(before), [], "a cancelled render leaves no intermediate files")
    }

    /// The sound of the first `seconds` and of a later stretch of a movie, as RMS.
    private func rms(_ url: URL, _ range: CMTimeRange) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)),
              let stream = CutVerifier.PCMStream(asset: asset, track: track, range: range, settings: CutVerifier.pcmSettings(sampleRate: 48_000, channels: 2)) else {
            XCTFail("no sound in \(url.lastPathComponent)"); return 0
        }
        let samples = stream.take(Int(range.duration.seconds * 48_000) * 2)
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count)).squareRoot()
    }

    /// A cut with a one-second fade in, with a picture-in-picture over its first two seconds. The stretch under the overlay
    /// is rendered into one clip; before, that clip took only the cut's volume and the fade in was gone.
    func testACutsFadeInSurvivesAnOverlay() async throws {
        let base = SourceRef(url: try fixture("A1.mov")), top = SourceRef(url: try fixture("A2.mov"))
        let overlay = OverlaySegment(source: top, start: r(0), end: r(2), outputStart: r(0), style: OverlayStyle(), volume: 0)
        func rendered(fadeIn: Double) async throws -> (URL, PreparedPlan) {
            let plan = try await EditPlan(segments: [CutSegment(source: base, start: r(0), end: r(6), fadeIn: fadeIn)], overlays: [overlay]).snappedToFrames()
            let prepared = try await DissolvePlan.prepare(plan)
            guard let first = prepared.plan.segments.first, first.prerendered, let url = first.source.url else {
                prepared.cleanup(); throw XCTSkip("the overlay was not rendered into its own clip")
            }
            return (url, prepared)
        }
        let (faded, fadedPlan) = try await rendered(fadeIn: 1)
        defer { fadedPlan.cleanup() }
        let (plain, plainPlan) = try await rendered(fadeIn: 0)
        defer { plainPlan.cleanup() }

        let head = CMTimeRange(start: .zero, duration: CMTime(seconds: 0.15, preferredTimescale: 600))
        let middle = CMTimeRange(start: CMTime(seconds: 1.3, preferredTimescale: 600), duration: CMTime(seconds: 0.5, preferredTimescale: 600))
        let plainHead = try await rms(plain, head), fadedHead = try await rms(faded, head)
        let plainMiddle = try await rms(plain, middle), fadedMiddle = try await rms(faded, middle)
        try XCTSkipIf(plainHead < 1e-3, "the clip is silent at its start; nothing to compare")
        XCTAssertLessThan(fadedHead, plainHead * 0.3, "the first 0.15 s must be faded in (\(fadedHead) vs \(plainHead))")
        XCTAssertEqual(fadedMiddle, plainMiddle, accuracy: plainMiddle * 0.1 + 1e-4, "after the fade the sound is at full volume")
    }

    /// The prepared dissolves, gaps and overlays of a plan whose overlay render fails are removed with the failure.
    func testAFailedPrepareLeavesNoFiles() async throws {
        let base = SourceRef(url: try fixture("A1.mov"))
        // an overlay whose source has no video track: the composite render throws after the files were named
        let silentAudioOnly = FileManager.default.temporaryDirectory.appendingPathComponent("audio-only-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: silentAudioOnly) }
        let asset = AVURLAsset(url: base.url!)
        let composition = AVMutableComposition()
        guard let audio = try await asset.loadTracks(withMediaType: .audio).first,
              let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else { throw XCTSkip("no audio to build the fixture") }
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 4, preferredTimescale: 600)), of: audio, at: .zero)
        try await CutExporter.runExport(session, to: silentAudioOnly, as: .m4a) { _ in }

        let plan = try await EditPlan(segments: [CutSegment(source: base, start: r(0), end: r(4)), CutSegment(source: base, start: r(5), end: r(9))],
                                      overlays: [OverlaySegment(source: SourceRef(url: silentAudioOnly), start: r(0), end: r(1), outputStart: r(1), style: OverlayStyle(), volume: 0)]).snappedToFrames()
        let before = engineTempFiles()
        do {
            let prepared = try await DissolvePlan.prepare(plan)
            prepared.cleanup()
            XCTFail("an overlay without a picture must fail")
        } catch {}
        XCTAssertEqual(engineTempFiles().subtracting(before), [], "a failed prepare leaves no intermediate files")
    }
}
