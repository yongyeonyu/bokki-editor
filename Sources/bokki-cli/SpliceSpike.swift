import AVFoundation
import BOKKICore
import CoreMedia
import VideoToolbox

/// Spike S1: can a re-encoded segment be spliced between passthrough segments in ONE movie?
/// Re-encodes [reStart, reEnd) of the source's video track with HEVC (10-bit when the source is 10-bit,
/// colour properties and rotation preserved), then assembles
///   [source 0..reStart) + [re-encoded] + [source reEnd..end)
/// with a passthrough composition export and reports the sample descriptions of the result.
enum SpliceSpike {
    static func run(input: URL, output: URL, reStart: Double, reEnd: Double, bitrate: Int) async throws {
        let dir = output.deletingLastPathComponent()
        let intermediate = dir.appendingPathComponent("splice-intermediate.mov")
        try? FileManager.default.removeItem(at: intermediate)
        try? FileManager.default.removeItem(at: output)

        let asset = AVURLAsset(url: input)
        let tracks = try await asset.load(.tracks)
        guard let video = tracks.first(where: { $0.mediaType == .video }) else { fatalError("no video") }
        let total = try await video.load(.timeRange).end
        let grid = try await FrameGrid.load(input)
        let start = grid.nearest(CMTime(seconds: reStart, preferredTimescale: 600))
        let end = grid.nearest(CMTime(seconds: reEnd, preferredTimescale: 600))
        print("re-encode range: \(String(format: "%.4f", start.seconds)) .. \(String(format: "%.4f", end.seconds)) s of \(String(format: "%.4f", total.seconds)) s")

        try await reencode(asset: asset, video: video, range: CMTimeRange(start: start, end: end), to: intermediate, bitrate: bitrate)
        let interSize = (try? FileManager.default.attributesOfItem(atPath: intermediate.path)[.size] as? Int) ?? 0
        print("intermediate: \(interSize) bytes")

        // Assemble: original | re-encoded | original (+ audio straight from the source for the whole timeline)
        let composition = AVMutableComposition()
        let cv = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let interAsset = AVURLAsset(url: intermediate)
        let interVideo = try await interAsset.loadTracks(withMediaType: .video)[0]
        try cv.insertTimeRange(CMTimeRange(start: .zero, end: start), of: video, at: .zero)
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: end - start), of: interVideo, at: start)
        try cv.insertTimeRange(CMTimeRange(start: end, end: total), of: video, at: end)
        cv.preferredTransform = try await video.load(.preferredTransform)
        if let audio = tracks.first(where: { $0.mediaType == .audio }),
           let ca = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try ca.insertTimeRange(CMTimeRange(start: .zero, end: total), of: audio, at: .zero)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { fatalError("no session") }
        session.outputURL = output
        session.outputFileType = .mov
        await session.export()
        guard session.status == .completed else { throw session.error ?? CoreError("splice export failed") }
        print("spliced output: \(output.path)")
    }

    static func reencode(asset: AVURLAsset, video: AVAssetTrack, range: CMTimeRange, to url: URL, bitrate: Int) async throws {
        let size = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let fps = try await video.load(.nominalFrameRate)
        let format = try await video.load(.formatDescriptions).first
        func ext(_ key: CFString) -> String? { format.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: key) as? String } }
        let bits = (format.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int }) ?? 8
        let tenBit = bits >= 10 || (ext(kCMFormatDescriptionExtension_TransferFunction)?.contains("HLG") ?? false)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let pixel = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixel])
        reader.add(output)

        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()),
                AVVideoProfileLevelKey: tenBit ? (kVTProfileLevel_HEVC_Main10_AutoLevel as String) : (kVTProfileLevel_HEVC_Main_AutoLevel as String),
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        if let p = ext(kCMFormatDescriptionExtension_ColorPrimaries), let t = ext(kCMFormatDescriptionExtension_TransferFunction), let m = ext(kCMFormatDescriptionExtension_YCbCrMatrix) {
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: p, AVVideoTransferFunctionKey: t, AVVideoYCbCrMatrixKey: m]
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = try await video.load(.naturalTimeScale)
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? CoreError("start failed") }
        writer.startSession(atSourceTime: .zero)

        let queue = DispatchQueue(label: "splice.reencode")
        var count = 0
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else { input.markAsFinished(); done.resume(); return }
                    // shift the segment to start at 0 so it can be placed anywhere
                    var timing = CMSampleTimingInfo()
                    CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
                    timing.presentationTimeStamp = timing.presentationTimeStamp - range.start
                    if timing.decodeTimeStamp.isValid { timing.decodeTimeStamp = timing.decodeTimeStamp - range.start }
                    var shifted: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &shifted)
                    if let shifted, input.append(shifted) { count += 1 }
                }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError("re-encode failed") }
        print("re-encoded \(count) frames (\(tenBit ? "10-bit" : "8-bit"), \(bitrate / 1_000_000) Mbps)")
    }
}
