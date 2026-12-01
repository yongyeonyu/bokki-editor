import AVFoundation
import XCTest
@testable import BOKKICore

/// A writer that fails part way through a pump: every input ends and the pump returns (`docs/ENGINE.md`, "A failed
/// append ends every input"). On the Mac this passed before that change too (2026-12-01): the failed writer still asked
/// the sound input once more, so it guards the pump's ending, not a reproduced hang.
final class PumpFailureTests: XCTestCase {
    private func clip(_ name: String) throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("missing clip \(url.path)") }
        return url
    }

    func testAFailedVideoAppendEndsTheSoundInputToo() async throws {
        let asset = AVURLAsset(url: try clip("A1.mov"))
        let videos = try await asset.loadTracks(withMediaType: .video), sounds = try await asset.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videos.first), sound = try XCTUnwrap(sounds.first)
        let size = try await video.load(.naturalSize)

        let reader = try AVAssetReader(asset: asset)
        let pixels: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        let videoOut = AVAssetReaderTrackOutput(track: video, outputSettings: pixels)
        let soundOut = AVAssetReaderTrackOutput(track: sound, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(videoOut); reader.add(soundOut)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pump-fail-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
        let soundIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000])
        videoIn.expectsMediaDataInRealTime = false; soundIn.expectsMediaDataInRealTime = false
        writer.add(videoIn); writer.add(soundIn)
        XCTAssertTrue(reader.startReading())
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        // From the 20th picture on, every picture goes back to time zero: the writer refuses it and fails.
        final class Count: @unchecked Sendable { var n = 0 }
        let count = Count()
        let rewind: @Sendable (CMSampleBuffer) -> CMSampleBuffer? = { sample in
            count.n += 1
            guard count.n >= 20 else { return nil }
            var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(sample), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            return copy
        }

        let returned = expectation(description: "the pump returns")
        Task {
            await Renderer.pump(pairs: [(videoIn, videoOut), (soundIn, soundOut)], videoInput: videoIn,
                                counter: Reencoder.FrameCounter(), keepVideo: nil, transformVideo: rewind)
            returned.fulfill()
        }
        await fulfillment(of: [returned], timeout: 60)
        XCTAssertEqual(writer.status, .failed, "the scenario needs a failed writer: \(String(describing: writer.error))")
        reader.cancelReading()
        writer.cancelWriting()
    }
}
