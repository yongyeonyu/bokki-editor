import AVFoundation
import BOKKIVerifyKit
import CryptoKit
import XCTest
@testable import BOKKICore

final class MediaSafetyTests: XCTestCase {
    func testRenderedAudioLagKeepsWindowEdgesAndTieOrder() {
        var seed: UInt64 = 87
        let samples: [Float] = (0..<14_401).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(Int(seed >> 48) - 32_768) / 32_768
        }
        for shift in [-1200, -16, -1, 0, 1, 33, 1200] {
            let output: [Float] = samples.indices.map { i in
                samples.indices.contains(i - shift) ? samples[i - shift] * 0.75 : 0
            }
            XCTAssertEqual(CutVerifier.renderedLag(samples, output, start: 1200, window: 12000, maxLag: 1200), shift)
        }
        let flat = [Float](repeating: 0.5, count: 32)
        XCTAssertEqual(CutVerifier.renderedLag(flat, flat, start: 5, window: 22, maxLag: 5), -5)
        XCTAssertNil(CutVerifier.renderedLag(flat, flat, start: 4, window: 22, maxLag: 5))
        XCTAssertNil(CutVerifier.renderedLag(flat, flat, start: 5, window: 23, maxLag: 5))
    }

    func testDecodedExportPlanRejectsInvalidRetiming() throws {
        var segment = CutSegment(source: URL(fileURLWithPath: "/test.mov"), start: RationalTime(.zero),
                                 end: RationalTime(value: 1, timescale: 1))
        func decode() throws -> CutSegment {
            try JSONDecoder().decode(CutSegment.self, from: JSONEncoder().encode(segment))
        }
        segment.speed = 1e16
        XCTAssertThrowsError(try decode())
        segment.speed = 1
        segment.timelapse = Timelapse(seconds: 1, fps: 30)
        XCTAssertNoThrow(try decode())
        segment.timelapse?.fps = 0
        XCTAssertThrowsError(try decode())
    }

    func testHighRateMotionWithSoundAfterCutAndReframe() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for rate in [120, 240] {
            let input = dir.appendingPathComponent("source\(rate).mov")
            let saved = dir.appendingPathComponent("saved\(rate).mov")
            let spec = VerifyVideoMaker.Spec(clip: 5, hevc: false, sampleRate: 48000, seconds: 1,
                name: "High rate", width: 320, height: 180, fps: rate)
            try await VerifyVideoMaker.make(spec, to: input)
            var source = SourceRef(url: input)
            source.adjust = ClipAdjust(zoom: 1.1, offsetX: 0.03)
            let plan = EditPlan(segments: [
                CutSegment(source: source, start: RationalTime(.zero), end: RationalTime(value: 1, timescale: 4)),
                CutSegment(source: source, start: RationalTime(value: 3, timescale: 4), end: RationalTime(value: 1, timescale: 1))
            ])
            let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: saved,
                container: .mov, options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
            XCTAssertTrue(report.ok, report.details.joined(separator: " "))
            let asset = AVURLAsset(url: saved)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let video = try XCTUnwrap(videoTracks.first)
            let audio = try XCTUnwrap(audioTracks.first)
            let videoRange = try await video.load(.timeRange)
            let audioRange = try await audio.load(.timeRange)
            XCTAssertEqual(videoRange.duration.seconds, 0.5, accuracy: 0.0001)
            XCTAssertEqual(audioRange.start.seconds, videoRange.start.seconds, accuracy: 0.002)
            XCTAssertEqual(audioRange.end.seconds, videoRange.end.seconds, accuracy: 0.002)
            let times = try await CutVerifier.videoTiming(asset: asset, track: video, range: videoRange,
                origin: videoRange.start, mapping: MediaEditIndex(segments: try await video.load(.segments)))
            XCTAssertEqual(times.shown.count, rate / 2)
            XCTAssertEqual(times.hiddenCount, 0)
            for (i, t) in times.shown.sorted(by: <).enumerated() {
                XCTAssertEqual(t.seconds, Double(i) / Double(rate), accuracy: 0.0001)
            }
        }
    }

    func testGenerated240FPSMovieHasUniformFrameTimes() async throws {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        let spec = VerifyVideoMaker.Spec(clip: 5, hevc: false, sampleRate: 48000, seconds: 1,
                                        name: "240fps", width: 320, height: 180, fps: 240)
        try await VerifyVideoMaker.make(spec, to: movie)
        let asset = AVURLAsset(url: movie)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let range = try await video.load(.timeRange)
        XCTAssertEqual(CMTimeCompare(range.end, CMTime(value: 1, timescale: 1)), 0)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return XCTFail("Could not open the synthetic movie") }
        var index: Int64 = 0
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            XCTAssertEqual(CMTimeCompare(pts, CMTime(value: index, timescale: 240)), 0, "frame \(index)")
            index += 1
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(index, 240)
    }

    func testCancelledVerifierStopsBeforeOpeningFiles() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            return try await Verifier.verify(source: missing, destination: missing) { _ in }
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation must not return a verification report")
        } catch is CancellationError {}
    }

    func testPacketRangesKeepPayloadAndRespectBlockBounds() throws {
        let bytes = Data([1, 2, 3, 4, 5, 6, 7, 8])
        var memory: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes.count,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &memory), noErr)
        let block = try XCTUnwrap(memory)
        XCTAssertEqual(bytes.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }, noErr)
        var digest = SHA256()
        try CutVerifier.updatePayload(&digest, block: block, offset: 1, length: 3)
        try CutVerifier.updatePayload(&digest, block: block, offset: 4, length: 4)
        try CutVerifier.updatePayload(&digest, block: block, offset: 8, length: 0)
        XCTAssertEqual(Data(digest.finalize()), Data(SHA256.hash(data: bytes.dropFirst())))
        XCTAssertEqual(try CutVerifier.hash(of: block), Data(SHA256.hash(data: bytes)))
        XCTAssertThrowsError(try CutVerifier.updatePayload(&digest, block: block, offset: 2, length: Int.max))
        XCTAssertThrowsError(try CutVerifier.updatePayload(&digest, block: block, offset: -1, length: 1))
    }

    func testExistingDestinationAndAdjacentFilesSurviveRejectedExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["original.mov", "original.staged.mov", "original.audio.mov"].map { folder.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        let asset = AVURLAsset(url: files[0])
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        do {
            try await StillMovie.write(XCTUnwrap(canvas.makeImage()), seconds: 1, to: files[0])
            XCTFail("A photo must not overwrite an existing file")
        } catch let error as CoreError {
            XCTAssertTrue(error.message.contains(files[0].path))
        }
        do {
            _ = try await Flattener.flatten(asset, to: files[0])
            XCTFail("An existing source must not be replaced")
        } catch let error as CoreError {
            XCTAssertTrue(error.message.contains(files[0].path))
        }
        let layer = AudioSegment(source: SourceRef(url: files[1]), start: RationalTime(.zero),
                                 end: RationalTime(value: 1, timescale: 1), outputStart: RationalTime(.zero), volume: 1)
        do {
            _ = try await AudioMix.apply(exported: files[0], audio: [layer], to: files[1])
            XCTFail("A sound layer must not be replaced by its own mix")
        } catch let error as CoreError {
            XCTAssertTrue(error.message.contains(files[1].path))
        }
        for file in files { XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8)) }
    }
}
