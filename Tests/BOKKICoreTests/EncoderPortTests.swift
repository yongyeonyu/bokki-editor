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

    /// BOKKI Encoder `7b1e7b9` (a 600-tick clock cannot hold 1001/30000, so 29.97 fps is written as frames 20 and 21
    /// ticks apart): the editor has the same thing when 29.97 is asked of clips that count in 600 ticks, and it is NOT
    /// fixed. A finer clock on the re-encoded pieces was tried and made them exact, but the saved movie's track still
    /// counts in the first clip's 600 ticks, so the result was the same. This test holds what is true today: the
    /// export verifies and no frame is more than 4 ms from the 29.97 grid (2.8 ms measured), so nothing drifts.
    func testAnExportAt2997FromA600TickClipDoesNotDrift() async throws {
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
        XCTAssertLessThan(worst, 0.004, "no frame is more than 4 ms from the 29.97 grid (2.8 ms measured: a tick of rounding and the join), so nothing drifts")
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
}
