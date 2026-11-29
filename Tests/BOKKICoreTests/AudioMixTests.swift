import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// A sound layer taken from a video that has no sound: the export must still finish. The layer is left out with a note,
/// nothing is written over the export, and the picture is kept as it is. Until this, `AudioMix.apply` threw
/// "None of the sounds can be mixed." and the whole export failed — a silent video is not a broken video.
final class AudioMixTests: XCTestCase {
    // MARK: fixtures

    private func fixture(_ name: String) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-mix/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        // …/Tests/BOKKICoreTests/AudioMixTests.swift → the repo root
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else {
            throw XCTSkip("missing clip \(from.path) — this test needs A1.mov, A2.mov and B.mov")
        }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    /// The same picture with no sound track at all: what the app sees when a silent video is picked for a sound layer.
    private func silentCopy(of url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw XCTSkip("no video track in \(url.lastPathComponent)")
        }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw XCTSkip("couldn't add a video track to the composition")
        }
        try track.insertTimeRange(try await video.load(.timeRange), of: video, at: .zero)
        track.preferredTransform = try await video.load(.preferredTransform)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("silent-\(UUID().uuidString).mov")
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw XCTSkip("no passthrough export session")
        }
        try await CutExporter.runExport(session, to: out, as: .mov) { _ in }
        return out
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }

    /// Four seconds of the fixture, exported the way the app exports (picture and its own sound).
    private func exported(_ base: URL) async throws -> URL {
        let plan = EditPlan(segments: [CutSegment(source: SourceRef(url: base), start: r(0), end: r(4))])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mix-base-\(UUID().uuidString).mov")
        _ = try await CutExporter.exportAdaptive(plan: plan, destination: out, container: .mov, options: ExportOptions()) { _ in }
        return out
    }

    private func layer(_ url: URL, at seconds: Double = 1, volume: Double = 0.6) -> AudioSegment {
        AudioSegment(source: SourceRef(url: url), start: r(0), end: r(3), outputStart: r(seconds), volume: volume)
    }

    private func scratch(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: url)
        return url
    }

    // MARK: tests

    /// The reported case: the only sound layer comes from a silent video. Nothing is mixed, nothing is written, and the
    /// caller is told which file was left out — instead of the export dying with "None of the sounds can be mixed."
    func testASilentLayerIsANoteAndTheExportIsKept() async throws {
        let base = try await exported(try fixture("A1.mov"))
        let silent = try await silentCopy(of: try fixture("B.mov"))
        let destination = scratch("mix-silent")

        let mix = try await AudioMix.apply(exported: base, audio: [layer(silent)], to: destination)

        XCTAssertFalse(mix.mixed, "nothing had sound, so nothing was mixed")
        XCTAssertEqual(mix.layers, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "no file is written when nothing is mixed")
        XCTAssertTrue(mix.notes.contains { $0.contains(silent.lastPathComponent) },
                      "the note names the file that was left out: \(mix.notes)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.path), "the export is still there, untouched")
    }

    /// The same silent layer next to one that does have sound: only the silent one is dropped, and the mix still verifies.
    func testASilentLayerIsSkippedWhenAnotherOneHasSound() async throws {
        let base = try await exported(try fixture("A1.mov"))
        let silent = try await silentCopy(of: try fixture("B.mov"))
        let loud = try fixture("A2.mov")
        let destination = scratch("mix-one-silent")

        let loudLayer = layer(loud, at: 2, volume: 0.5)
        let mix = try await AudioMix.apply(exported: base, audio: [layer(silent), loudLayer], to: destination)

        XCTAssertTrue(mix.mixed, "one layer had sound")
        XCTAssertEqual(mix.layers, 1, "the silent layer is not counted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(mix.notes.contains { $0.contains(silent.lastPathComponent) }, "and it is still named in the notes: \(mix.notes)")

        let report = try await AudioMix.verify(original: base, mixed: destination, audio: [loudLayer])
        XCTAssertTrue(report.ok, report.failures.joined(separator: " | "))
    }

    /// Music, a video's sound and a built-in sound effect at the same time (three lanes since format 7): all three are
    /// mixed and the mix verifies.
    func testThreeSoundsAtOnceIncludingABuiltInEffectAreMixed() async throws {
        let base = try await exported(try fixture("A1.mov"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ding = root.appendingPathComponent("App/Sources/Resources/SFX/sfx-ding.m4a")
        guard FileManager.default.fileExists(atPath: ding.path) else { throw XCTSkip("no built-in effect at \(ding.path) (tools/make_sfx.py makes them)") }
        let destination = scratch("mix-three")

        let effect = AudioSegment(source: SourceRef(url: ding), start: r(0), end: r(0.8), outputStart: r(1.5), volume: 1)
        let layers = [layer(try fixture("A2.mov"), at: 1, volume: 0.5), layer(try fixture("B.mov"), at: 1, volume: 0.4), effect]
        let mix = try await AudioMix.apply(exported: base, audio: layers, to: destination)

        XCTAssertTrue(mix.mixed)
        XCTAssertEqual(mix.layers, 3, "all three are in the mix: \(mix.notes)")
        let report = try await AudioMix.verify(original: base, mixed: destination, audio: layers)
        XCTAssertTrue(report.ok, report.failures.joined(separator: " | "))
    }

    /// A short sound effect whose sample rate differs from the file's (a 44.1 kHz effect on an iPhone's 48 kHz video, or on
    /// the app's 32 kHz export of the sample videos) lands where it was put and the mix verifies. Found on the simulator
    /// 2026-11-29: the audio mix's own rate conversion put a layer 3.75 ms early at 48 kHz and 12.7 ms late at 32 kHz, and
    /// an effect under a second never had its placement fitted, so the export was refused ("94% off around 20 s").
    func testAShortEffectAtAnotherSampleRateLandsOnTimeAndVerifies() async throws {
        let base = try await exported(try fixture("A1.mov"))          // 44.1 kHz sound
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ding = root.appendingPathComponent("App/Sources/Resources/SFX/sfx-ding.m4a")
        guard FileManager.default.fileExists(atPath: ding.path) else { throw XCTSkip("no built-in effect at \(ding.path) (tools/make_sfx.py makes them)") }
        let dingAsset = AVURLAsset(url: ding)
        let dingTracks = try await dingAsset.loadTracks(withMediaType: .audio)
        let dingTrack = try XCTUnwrap(dingTracks.first)
        let dingRange = try await dingTrack.load(.timeRange)
        for rate in [32_000.0, 48_000.0] {
            let other = try await AudioMix.convert(asset: dingAsset, track: dingTrack, range: dingRange, rate: rate)
            defer { try? FileManager.default.removeItem(at: other) }
            let destination = scratch("mix-rate")
            let effect = AudioSegment(source: SourceRef(url: other), start: r(0), end: r(0.8), outputStart: r(1.25), volume: 1)
            let mix = try await AudioMix.apply(exported: base, audio: [effect], to: destination)
            XCTAssertTrue(mix.mixed)
            let report = try await AudioMix.verify(original: base, mixed: destination, audio: [effect])
            XCTAssertTrue(report.ok, "\(Int(rate)) Hz effect: \(report.failures.joined(separator: " | ")) — \(report.details)")
        }
    }

    /// No layers at all is not a failure either: the caller asked for nothing to be laid over the picture.
    func testNoLayersIsNotAFailure() async throws {
        let base = try await exported(try fixture("A1.mov"))
        let destination = scratch("mix-none")

        let mix = try await AudioMix.apply(exported: base, audio: [], to: destination)

        XCTAssertFalse(mix.mixed)
        XCTAssertTrue(mix.notes.isEmpty, "nothing was asked for, so there is nothing to explain")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}
