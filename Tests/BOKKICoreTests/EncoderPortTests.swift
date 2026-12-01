import AVFoundation
import XCTest
@testable import BOKKICore

/// Flaws fixed in the BOKKI Encoder app (2026-11) that the editor's own re-encoding could share: each test here
/// reproduces one in the editor's code (see `docs/ENGINE.md`, "Fixes taken from BOKKI Encoder").
final class EncoderPortTests: XCTestCase {
    private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    private func fixture(_ name: String) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-port/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    /// The presentation times of a file's video frames, in order.
    private func frameTimes(of url: URL) async throws -> [CMTime] {
        let asset = AVURLAsset(url: url)
        let track = try await XCTUnwrapAsync(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var times: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample)) } }
        return times.sorted { CMTimeCompare($0, $1) < 0 }
    }

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

    /// BOKKI Encoder `546b1a4`: the export session's state sequence traps when a short export finishes between its two
    /// status reads. The trap is a race that kills the process, so the guard is on the source: progress is polled.
    func testExportProgressIsPolledNotReadFromTheStateSequence() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/BOKKICore")
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains(".states(updateInterval"), "\(file.lastPathComponent) reads AVAssetExportSession.states: poll session.progress instead")
        }
    }

    /// BOKKI Encoder `7b1e7b9`: a 600-tick clock cannot hold 1001/30000, so 29.97 fps asked of clips that count in 600
    /// ticks came out 20/20/20/21 ticks apart (2.8 ms off). The rendered pieces and the saved track now count on a clock
    /// that holds the chosen rate (`ConformTarget.clock(holding:from:)`, 30000 here): every step is 1001/30000 s except at
    /// the join, where a 2 s cut (59.94 frames) ends on its own length.
    func testAnExportAt2997FromA600TickClipIsOnTheGrid() async throws {
        let a = try fixture("A1.mov"), b = try fixture("A2.mov")
        let plan = EditPlan(segments: [CutSegment(source: a, start: RationalTime(.zero), end: RationalTime(t(2))),
                                       CutSegment(source: b, start: RationalTime(t(1)), end: RationalTime(t(3)))])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("port-export-2997-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let options = ExportOptions(conformJoins: true, joinFade: 0.008, output: OutputSpec(width: 1280, height: 720, fit: .fit, bitsPerPixel: nil, frameRate: 29.97))
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: out, container: .mov, options: options, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))
        let times = try await frameTimes(of: out)
        XCTAssertEqual(Double(times.count), 4 * 30000.0 / 1001.0, accuracy: 1.5, "four seconds at 29.97")
        let first = try XCTUnwrap(times.first)
        let worst = times.enumerated().map { abs(CMTimeSubtract($0.element, first).seconds - Double($0.offset) * 1001.0 / 30000.0) }.max() ?? 1
        let track = try await AVURLAsset(url: out).loadTracks(withMediaType: .video).first
        let timescale = try await XCTUnwrap(track).load(.naturalTimeScale)
        XCTAssertEqual(timescale % 30000, 0, "the saved track's clock holds 1001/30000")
        let steps = zip(times.dropFirst(), times).map { CMTimeSubtract($0, $1).convertScale(30000, method: .roundHalfAwayFromZero).value }
        let off = steps.filter { $0 != 1001 }
        XCTAssertLessThanOrEqual(off.count, 1, "every step is one 29.97 frame except at the one join: \(off)")
        XCTAssertTrue(off.allSatisfy { $0 > 0 && $0 < 1001 }, "the join step is shorter than a frame, not longer: \(off)")
        XCTAssertLessThan(worst, 0.0035, "no frame drifts from the grid by more than the join's shortfall (2.0 ms measured, 2.8 ms before)")
    }

    /// BOKKI Encoder `4473680`: two writer inputs fed one after the other (all the picture, then all the sound) can stall
    /// the writer for good once the first is far ahead. A one-minute empty stretch with sound must still be written.
    func testALongEmptyStretchWithSoundIsWritten() async throws {
        let a = try fixture("A1.mov")
        let target = try await ConformTarget.make(asset: AVURLAsset(url: a))
        XCTAssertTrue(target.hasAudio, "the reference has sound, so the stretch gets silence")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("port-filler-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let frames = 1800
        let done = expectation(description: "the stretch is written")
        final class Box: @unchecked Sendable { var frames = 0; var error: Error? }
        let box = Box()
        let work = Task {
            do { box.frames = try await Renderer.renderFiller(reference: AVURLAsset(url: a), frames: frames, target: target, to: out, bitrateScale: 1).frames }
            catch { box.error = error }
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 120)
        work.cancel()
        XCTAssertNil(box.error)
        XCTAssertEqual(box.frames, frames)
        let made = AVURLAsset(url: out)
        let length = try await made.load(.duration).seconds
        XCTAssertEqual(length, CMTimeMultiply(target.frameDuration, multiplier: Int32(frames)).seconds, accuracy: 0.05)
        let sound = try await XCTUnwrapAsync(try await made.loadTracks(withMediaType: .audio).first)
        let soundLength = try await sound.load(.timeRange).duration.seconds
        XCTAssertEqual(soundLength, length, accuracy: 0.05, "the silence is as long as the picture")
    }

    // MARK: - generated clips (ffmpeg on this Mac; skipped without it)

    /// A 3 s clip made by ffmpeg into /tmp/bokki-port (kept between runs): `video` and `audio` are ffmpeg arguments.
    private func generated(_ name: String, _ arguments: [String]) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-port/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let ffmpeg else { throw XCTSkip("no ffmpeg to make \(name)") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-hide_banner", "-loglevel", "error", "-y"] + arguments + [out.path]
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: out.path) else { throw XCTSkip("ffmpeg could not make \(name)") }
        return out
    }

    /// 720p H.264 at `fps` with pink noise at `rate` Hz, `channels` channels, AAC. Noise, not a tone: the verifier finds the
    /// sound's offset by correlation, and a pure tone matches itself every period (a 440 Hz sine at 22.05 kHz was "451
    /// samples off", nine periods, with nothing wrong).
    private func clip(fps: String, rate: Int, channels: Int) throws -> URL {
        let name = "port-noise-\(fps.replacingOccurrences(of: "/", with: "_"))fps-\(rate)hz-\(channels)ch.mov"
        return try generated(name, ["-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=\(fps):duration=3",
                                    "-f", "lavfi", "-i", "anoisesrc=color=pink:sample_rate=\(rate):amplitude=0.3:duration=3:seed=7",
                                    "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "12",
                                    "-c:a", "aac", "-ar", "\(rate)", "-ac", "\(channels)", "-shortest"])
    }

    /// Saves `plan` the way the editor does: frames snapped, dissolves rendered, then copied or re-encoded and verified.
    private func exportVerified(_ plan: EditPlan, _ label: String) async throws -> (URL, VerifyReport) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("port-\(label)-\(UUID().uuidString).mov")
        let prepared = try await DissolvePlan.prepare(try await plan.snappedToFrames(), output: ExportOptions().output)
        defer { prepared.cleanup() }
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: ExportOptions(),
                                                                  progress: { _ in }, verifyProgress: { _ in })
        return (out, report)
    }

    /// BOKKI Encoder `567f473` (AAC refuses a bitrate outside its range for the sample rate and channel count: "Cannot
    /// Encode Media"): the editor writes at least 64 kb/s a channel. A cut whose sound is re-encoded (its volume changed)
    /// from a low-rate source, as in old phone or messenger videos, must still save; and so must more than two channels.
    func testSoundAtLowSampleRatesOrSixChannelsIsReencoded() async throws {
        for (rate, channels) in [(8000, 1), (16000, 1), (22050, 2), (48000, 6)] {
            let source = try clip(fps: "30", rate: rate, channels: channels)
            let plan = EditPlan(segments: [CutSegment(source: source, start: RationalTime(.zero), end: RationalTime(t(2)), volume: 0.5)])
            do {
                let (out, report) = try await exportVerified(plan, "rate\(rate)")
                defer { try? FileManager.default.removeItem(at: out) }
                XCTAssertTrue(report.ok, "\(rate) Hz \(channels) ch: " + report.failures.joined(separator: " | "))
                let sound = try await AVURLAsset(url: out).loadTracks(withMediaType: .audio)
                XCTAssertFalse(sound.isEmpty, "\(rate) Hz \(channels) ch: the saved video has sound")
            } catch {
                XCTFail("\(rate) Hz \(channels) ch: \(error.localizedDescription)")
            }
        }
    }

    /// The same, with music laid over a low-rate video: the mix is written in the video's own format (always stereo,
    /// at least 128 kb/s), so an 8 kHz video with music must still save.
    func testMusicOverALowSampleRateVideoIsMixed() async throws {
        let base = try clip(fps: "30", rate: 8000, channels: 1)
        let music = try clip(fps: "30", rate: 44100, channels: 2)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("port-mix8k-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: destination) }
        let layer = AudioSegment(source: SourceRef(url: music), start: RationalTime(.zero), end: RationalTime(t(2)), outputStart: RationalTime(t(0.5)), volume: 0.6)
        do {
            let mix = try await AudioMix.apply(exported: base, audio: [layer], to: destination)
            XCTAssertTrue(mix.mixed, "the music is mixed: \(mix.notes)")
            let report = try await AudioMix.verify(original: base, mixed: destination, audio: [layer])
            XCTAssertTrue(report.ok, report.failures.joined(separator: " | "))
        } catch {
            XCTFail("music over an 8 kHz video: \(error.localizedDescription)")
        }
    }

    /// The shape of the device check of 2026-12-01 (iPhone 11 Pro): 48 kHz stereo music from 1 s to past the end over a 10 s
    /// 8 kHz mono video. The iPhone refused it because its audio mix made the mono sound 3 dB louder (the Mac's does not, so
    /// this passed before the fix too); `AudioMix.apply` now makes a non-stereo track stereo itself. Noise and a tone.
    func testLongMusicOverAnEightKilohertzVideo() async throws {
        for kind in ["noise", "tone"] {
            let source = kind == "tone" ? "sine=frequency=440" : "anoisesrc=color=pink:amplitude=0.3:seed=7"
            func make(_ rate: Int, _ channels: Int) throws -> URL {
                try generated("port-long-\(kind)-\(rate)hz-\(channels)ch.mov",
                              ["-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30:duration=10",
                               "-f", "lavfi", "-i", "\(source):sample_rate=\(rate):duration=10",
                               "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "30",
                               "-c:a", "aac", "-ar", "\(rate)", "-ac", "\(channels)", "-shortest"])
            }
            let base = try make(8000, 1), music = try make(48000, 2)
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("port-long-\(kind)-\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: destination) }
            let layer = AudioSegment(source: SourceRef(url: music), start: RationalTime(.zero), end: RationalTime(t(9.977)), outputStart: RationalTime(t(1)))
            let mix = try await AudioMix.apply(exported: base, audio: [layer], to: destination)
            let report = try await AudioMix.verify(original: base, mixed: destination, audio: [layer])
            XCTAssertTrue(mix.mixed, "\(kind): \(mix.notes)")
            XCTAssertTrue(report.ok, "\(kind): " + report.failures.joined(separator: " | "))
        }
    }

    /// `CutVerifier.PCMStream` at another rate than the file's: every sample where it belongs. A 440 Hz tone is read 48 → 8 kHz
    /// and 8 → 48 kHz; its phase must stay within 0.05 ms of the tone's own clock all the way through, and the length within a
    /// few frames. The iPhone's reader conversion jumped 0.9 ms and drifted (2026-12-01); the stream now converts by itself.
    func testSoundReadAtAnotherRateKeepsItsTiming() async throws {
        for (fileRate, readRate) in [(48000, 8000.0), (8000, 48000.0), (44100, 48000.0)] {
            let file = try generated("port-tone-\(fileRate).mov", ["-f", "lavfi", "-i", "testsrc2=size=320x240:rate=30:duration=10",
                                                                  "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=\(fileRate):duration=10",
                                                                  "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-ar", "\(fileRate)", "-ac", "2", "-shortest"])
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let track = try XCTUnwrap(tracks.first)
            let range = try await track.load(.timeRange)
            let stream = try XCTUnwrap(CutVerifier.PCMStream(asset: asset, track: track, range: range, settings: CutVerifier.pcmSettings(sampleRate: readRate, channels: 2)))
            var left: [Float] = []
            while true { let chunk = stream.take(65536); if chunk.isEmpty { break }; left += stride(from: 0, to: chunk.count, by: 2).map { chunk[$0] } }
            let expected = range.duration.seconds * readRate
            XCTAssertEqual(Double(left.count), expected, accuracy: readRate * 0.002, "\(fileRate) → \(Int(readRate)): length")
            // phase of the tone in 20 ms windows against sin(2π·440·t)
            let window = Int(readRate * 0.02)
            var worst = 0.0, at = 0.0
            for start in stride(from: Int(readRate * 0.1), to: left.count - window - Int(readRate * 0.1), by: window) {
                var c = 0.0, s = 0.0
                for i in 0..<window { let t = Double(start + i) / readRate; c += Double(left[start + i]) * cos(2 * .pi * 440 * t); s += Double(left[start + i]) * sin(2 * .pi * 440 * t) }
                // sin(ωt) has phase -π/2 against cos: the offset in ms from there
                var d = atan2(s, c) - .pi / 2
                d = (d + .pi).truncatingRemainder(dividingBy: 2 * .pi); if d < 0 { d += 2 * .pi }; d -= .pi
                let ms = abs(d / (2 * .pi * 440) * 1000)
                if ms > worst { worst = ms; at = Double(start) / readRate }
            }
            print("PCMSTREAM \(fileRate) → \(Int(readRate)): \(left.count) frames (expected \(Int(expected))), worst phase \(String(format: "%.3f", worst)) ms at \(String(format: "%.2f", at)) s")
            XCTAssertLessThan(worst, 0.05, "\(fileRate) → \(Int(readRate)): the tone is \(worst) ms off at \(at) s")
        }
    }

    /// Odd nominal frame rates (PAL 25, film 23.976, 59.94, 15 from screen captures and older phones): two cuts with a
    /// dissolve between them (the dissolve is rendered at the clip's rate) and one at double speed save and verify.
    func testOddFrameRatesRenderAndVerify() async throws {
        for fps in ["25", "24000/1001", "60000/1001", "15"] {
            let source = try clip(fps: fps, rate: 48000, channels: 2)
            let plan = EditPlan(segments: [CutSegment(source: source, start: RationalTime(.zero), end: RationalTime(t(1.5)), transitionOut: 0.5),
                                           CutSegment(source: source, start: RationalTime(t(1.5)), end: RationalTime(t(3)), speed: 2)])
            do {
                let (out, report) = try await exportVerified(plan, "fps")
                defer { try? FileManager.default.removeItem(at: out) }
                XCTAssertTrue(report.ok, "\(fps) fps: " + report.failures.joined(separator: " | "))
            } catch {
                XCTFail("\(fps) fps: \(error.localizedDescription)")
            }
        }
    }
}
