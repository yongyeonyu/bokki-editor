import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// AVFoundation's mixers do not hold a volume set with `setVolume(_:at:)` until the next command, whatever the documentation
/// says: they glide from one such point to the next. Measured with pure tones on `AVAssetReaderAudioMixOutput` and on
/// `AVAssetExportSession` (2026-11-17): 0.5 at 0 s and 1.0 at 5 s plays as a five-second rise, though the parameters object
/// itself reports a level stretch. A stretch written as a ramp from a value to the same value is held, and the next command
/// is then a step. `FadeEnvelope.apply` writes its level stretches that way; these tests keep it so.
final class VolumeHoldTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-volume-hold", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func fixture(_ name: String) throws -> URL {
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }
    private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    private static let amplitude = 0.25

    /// A ten-second 440 Hz tone, uncompressed: nothing but the mix changes its level.
    private func tone() throws -> URL {
        let url = dir.appendingPathComponent("tone-440.caf")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let rate = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                                               AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false])
        let count = AVAudioFrameCount(10 * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for i in 0..<Int(count) { buffer.floatChannelData![0][i] = Float(Self.amplitude * sin(2 * .pi * 440 * Double(i) / rate)) }
        try file.write(from: buffer)
        return url
    }

    /// The gain the mix applied to the tone in [from, from + length], read the way the engine's renders read their sound.
    private func gain(of composition: AVComposition, track: AVCompositionTrack, mix: AVAudioMix, from: Double, length: Double) throws -> Double {
        let reader = try AVAssetReader(asset: composition)
        reader.timeRange = CMTimeRange(start: .zero, duration: t(10))
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
        ])
        output.audioMix = mix
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: bytes / 4)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            samples += chunk
        }
        let first = Int(from * 48_000), last = min(Int((from + length) * 48_000), samples.count)
        guard last > first else { return 0 }
        let power = samples[first..<last].reduce(0.0) { $0 + Double($1 * $1) } / Double(last - first)
        return power.squareRoot() * 2.0.squareRoot() / Self.amplitude
    }

    /// Two pieces on one sound track, as the preview's main track and an overlay render's base track have them: the first at
    /// half volume for five seconds, the second at full volume. The first must stay at half to its end, not rise towards the second.
    func testAPieceKeepsItsVolumeUntilTheNextPieceStarts() async throws {
        let asset = AVURLAsset(url: try tone())
        let source = try await asset.loadTracks(withMediaType: .audio)[0]
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: t(10)), of: source, at: .zero)
        let parameters = AVMutableAudioMixInputParameters(track: track)
        let level = FadeEnvelope.points(fadeIn: 0, fadeOut: 0, duration: 5)
        FadeEnvelope.apply(level, volume: 0.5, to: parameters, at: .zero, length: 5)
        FadeEnvelope.apply(level, volume: 1, to: parameters, at: t(5), length: 5)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]

        for from in [0.5, 2.5, 4.5, 4.9] {
            XCTAssertEqual(try gain(of: composition, track: track, mix: mix, from: from, length: 0.05), 0.5, accuracy: 0.01,
                           "the first piece is at half volume at \(from) s")
        }
        for from in [5.1, 7.5] {
            XCTAssertEqual(try gain(of: composition, track: track, mix: mix, from: from, length: 0.05), 1, accuracy: 0.01,
                           "the second piece is at full volume at \(from) s")
        }
    }

    /// A muted piece between two others stays silent, and the pieces beside it keep their level up to it and from it on.
    func testAMutedPieceBetweenTwoOthersIsSilentThroughout() async throws {
        let asset = AVURLAsset(url: try tone())
        let source = try await asset.loadTracks(withMediaType: .audio)[0]
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: t(10)), of: source, at: .zero)
        let parameters = AVMutableAudioMixInputParameters(track: track)
        FadeEnvelope.apply(FadeEnvelope.points(fadeIn: 0, fadeOut: 0, duration: 4), volume: 1, to: parameters, at: .zero, length: 4)
        FadeEnvelope.apply(FadeEnvelope.points(fadeIn: 0, fadeOut: 0, duration: 2), volume: 0, to: parameters, at: t(4), length: 2)
        FadeEnvelope.apply(FadeEnvelope.points(fadeIn: 0, fadeOut: 0, duration: 4), volume: 1, to: parameters, at: t(6), length: 4)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]

        XCTAssertEqual(try gain(of: composition, track: track, mix: mix, from: 2, length: 0.05), 1, accuracy: 0.01, "full volume in the middle of the first piece")
        XCTAssertEqual(try gain(of: composition, track: track, mix: mix, from: 3.9, length: 0.05), 1, accuracy: 0.01, "and just before the muted one")
        for from in [4.1, 5, 5.9] {
            XCTAssertEqual(try gain(of: composition, track: track, mix: mix, from: from, length: 0.05), 0, accuracy: 0.01, "the muted piece is silent at \(from) s")
        }
        XCTAssertEqual(try gain(of: composition, track: track, mix: mix, from: 6.1, length: 0.05), 1, accuracy: 0.01, "full volume again right after it")
    }

    private func rms(_ url: URL, from: Double, length: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let range = CMTimeRange(start: t(from), duration: t(length))
        guard let track = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)),
              let stream = CutVerifier.PCMStream(asset: asset, track: track, range: range, settings: CutVerifier.pcmSettings(sampleRate: 48_000, channels: 2)) else {
            XCTFail("no sound in \(url.lastPathComponent)"); return 0
        }
        let samples = stream.take(Int(length * 48_000) * 2)
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count)).squareRoot()
    }

    /// The same in an export: two cuts under one picture-in-picture are rendered into one clip, the second at a quarter of the
    /// volume. The first cut must sound as it does beside a cut at full volume; before, it sank towards the second cut's level
    /// from its first frame on.
    func testACutKeepsItsVolumeBesideAQuieterCutUnderAnOverlay() async throws {
        let base = SourceRef(url: try fixture("A1.mov")), top = SourceRef(url: try fixture("A2.mov"))
        let overlay = OverlaySegment(source: top, start: r(0), end: r(6), outputStart: r(0), style: OverlayStyle(), volume: 0)
        func rendered(second: Double) async throws -> (URL, PreparedPlan) {
            let plan = try await EditPlan(segments: [CutSegment(source: base, start: r(0), end: r(4)),
                                                     CutSegment(source: base, start: r(6), end: r(8), volume: second)], overlays: [overlay]).snappedToFrames()
            let prepared = try await DissolvePlan.prepare(plan)
            guard let first = prepared.plan.segments.first, first.prerendered, let url = first.source.url, first.duration.seconds > 5.5 else {
                prepared.cleanup(); throw XCTSkip("the two cuts under the overlay were not rendered into one clip")
            }
            return (url, prepared)
        }
        let (quiet, quietPlan) = try await rendered(second: 0.25)
        defer { quietPlan.cleanup() }
        let (level, levelPlan) = try await rendered(second: 1)
        defer { levelPlan.cleanup() }

        // A1's sound is a 0.1 s tone about every 0.49 s, so each of these windows holds at least one tone
        let lateQuiet = try await rms(quiet, from: 2.9, length: 0.7), lateLevel = try await rms(level, from: 2.9, length: 0.7)
        let secondQuiet = try await rms(quiet, from: 4.3, length: 1.2), secondLevel = try await rms(level, from: 4.3, length: 1.2)
        try XCTSkipIf(lateLevel < 1e-3 || secondLevel < 1e-3, "the clip is silent there; nothing to compare (\(lateLevel), \(secondLevel))")
        XCTAssertEqual(lateQuiet / lateLevel, 1, accuracy: 0.1, "the first cut keeps its own volume near its end (\(lateQuiet) vs \(lateLevel))")
        XCTAssertEqual(secondQuiet / secondLevel, 0.25, accuracy: 0.05, "the second cut plays at a quarter (\(secondQuiet) vs \(secondLevel))")
    }

    /// Two stretches written one after the other for the same input must not overlap when the second starts where the first
    /// ends on the 96 000 clock. The preview wrote a cut's sound in two parts (before and under a dissolve) and started the
    /// second at a time rounded to 1/600 s: that began inside the first one's last ramp and AVFoundation threw
    /// ("The timeRange of a ramp must not overlap the timeRange of an existing ramp"), ending the app (build 88, found
    /// 2026-11-22 when a dissolve was applied to a cut with sound).
    func testTwoStretchesInARowNeverOverlap() {
        let composition = AVMutableComposition()
        let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        // a cut of 7.542 s whose dissolve takes the last 0.5 s: the sound is written as the part before it and the part under it
        let whole = 7.542, out = 0.5, tailStart = whole - out
        let parameters = AVMutableAudioMixInputParameters(track: track)
        let cursor = CMTime(seconds: 3.1, preferredTimescale: 600)
        FadeEnvelope.apply([], volume: 1, to: parameters, at: cursor, length: tailStart)
        let second = CMTimeAdd(cursor, CMTime(seconds: tailStart, preferredTimescale: 96_000))   // exactly where the first part ends
        FadeEnvelope.apply([], volume: 0.8, to: parameters, at: second, length: out, extra: { 1 - $0 / out })
        // many lengths: some round up, some down at 1/600
        for k in 0..<300 {
            let tail = 2 + Double(k) * 0.0137
            let p = AVMutableAudioMixInputParameters(track: track)
            let at = CMTime(seconds: Double(k) * 0.31, preferredTimescale: 600)
            FadeEnvelope.apply([], volume: 1, to: p, at: at, length: tail)
            FadeEnvelope.apply([], volume: 0.8, to: p, at: CMTimeAdd(at, CMTime(seconds: tail, preferredTimescale: 96_000)), length: 0.5, extra: { 1 - $0 / 0.5 })
        }
        XCTAssertEqual(track.trackID, parameters.trackID)
    }
}
