import AVFoundation
import BokkiEncoderCore
import VideoToolbox

/// Re-encodes a short video range with the SAME codec, size, frame rate, colour and bit depth as the source,
/// at a high bitrate. Used where copying is impossible or undesirable (the privacy cut's first GOP).
/// The output keeps the source's presentation times (shifted to start at zero) and starts on an IDR frame.
/// VideoToolbox carries Dolby Vision RPU and HDR metadata of the decoded frames into the new stream.
public enum Reencoder {
    /// Bitrate multiples tried in order; the last one is the "retry at higher quality" step.
    public static let bitrateLadder: [Double] = [2.0, 3.0]

    public static func render(
        asset: AVAsset,
        range: CMTimeRange,
        to url: URL,
        bitrateScale: Double
    ) async throws {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to re-encode.", "재인코딩할 영상 트랙이 없습니다."))
        }
        let config = try await VideoEncoderConfig.make(for: video, format: format, bitrateScale: bitrateScale)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
        reader.add(output)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = config.makeInput()
        writer.add(input)
        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the video to re-encode.", "재인코딩할 영상을 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start re-encoding.", "재인코딩을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)

        let frames = FrameCounter()
        await Renderer.cancellable { cancel in
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.reencode")) {
                while input.isReadyForMoreMediaData {
                    if cancel.isSet { input.markAsFinished(); done.resume(); return }
                    guard let sample = output.copyNextSampleBuffer() else { input.markAsFinished(); done.resume(); return }
                    guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                    // A reader that starts inside a GOP also hands out the frames it decoded to get there (leading pictures
                    // before the range). They are not part of the range and must not be re-encoded into it.
                    if CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), range.start) < 0 { continue }
                    // shift so the range starts at 0; it is placed back at the right output time by the composition
                    var timing = CMSampleTimingInfo()
                    CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
                    timing.presentationTimeStamp = CMTimeSubtract(timing.presentationTimeStamp, range.start)
                    if timing.decodeTimeStamp.isValid { timing.decodeTimeStamp = CMTimeSubtract(timing.decodeTimeStamp, range.start) }
                    var shifted: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &shifted)
                    guard let shifted else { continue }
                    // a failed append means the writer failed and will not ask again: stop here (its error is read below)
                    guard input.append(shifted) else { input.markAsFinished(); done.resume(); return }
                    frames.increment()
                }
            }
        }
        }
        try Renderer.stopIfCancelled(reader: reader, writer: writer, url: url)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the video to re-encode.", "재인코딩할 영상을 읽지 못했습니다.")) }
        // The last frame is held until the end of the range (screen recordings keep a frame on screen for seconds).
        writer.endSession(atSourceTime: range.duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Re-encoding failed.", "재인코딩에 실패했습니다.")) }
        guard frames.count > 0 else { throw CoreError(tr("Re-encoding produced no frames.", "재인코딩 결과에 프레임이 없습니다.")) }
    }

    /// Re-encodes `range` onto a fixed frame grid (`frameRate` frames a second, starting at zero): output frame k shows the
    /// latest source picture at or before k / frameRate. Used for variable-rate footage, whose own frame times would give
    /// a different number of frames than the grid the cut is measured on.
    public static func renderOnGrid(asset: AVAsset, range: CMTimeRange, to url: URL, bitrateScale: Double, frameRate: Double, frameCount: Int? = nil) async throws -> Int {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to re-encode.", "재인코딩할 영상 트랙이 없습니다."))
        }
        let frameSeconds = 1.0 / frameRate
        // the frame count is the grid's: given by the caller, or the whole frames in the range (a hundredth of a frame of slack)
        let count = frameCount ?? Int((range.duration.seconds / frameSeconds + 0.01).rounded(.down))
        let config = try await VideoEncoderConfig.make(for: video, format: format, bitrateScale: bitrateScale, sourceFrameCount: count)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
        reader.add(output)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // a fine movie timescale: the piece's length is kept to the sample, not to the movie's coarse ticks (2400/s rounds
        // every piece down by a few ticks, and the pieces are placed one after another)
        writer.movieTimeScale = 90000
        let input = config.makeInput()
        writer.add(input)
        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the video to re-encode.", "재인코딩할 영상을 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start re-encoding.", "재인코딩을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)

        // the picture times and lengths are whole ticks of the source's own media timescale: the piece then has exactly the
        // range's length in ticks (rounding each frame to a finer grid lost a tick per piece when the writer used the source's timescale)
        let ticks = Double(try await video.load(.naturalTimeScale))
        func tick(_ seconds: Double) -> Int64 { Int64((seconds * ticks).rounded()) }
        // Frames are written when the encoder asks for them (the same callback style the other re-encoders use); a polling
        // loop can wait forever on the device. Only this queue touches the state below.
        var pending = output.copyNextSampleBuffer()
        var shown: CMSampleBuffer?
        var k = 0
        var written = 0
        let onFrame = Reencoder.frameTick
        await Renderer.cancellable { cancel in
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.grid")) {
                while input.isReadyForMoreMediaData {
                    guard k < count, !cancel.isSet else { input.markAsFinished(); done.resume(); return }
                    let target = Double(k) * frameSeconds
                    // the picture shown at this grid time: the latest source picture not after it
                    while let next = pending, CMTimeGetSeconds(CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(next), range.start)) <= target + 1e-6 {
                        shown = next
                        pending = output.copyNextSampleBuffer()
                    }
                    guard let picture = shown ?? pending else { input.markAsFinished(); done.resume(); return }
                    // a fine timescale: a 600 ticks/s grid would round 42.2 fps frames to 14 or 15 ticks and drop pictures on insert
                    // the last picture runs to the end of the range, so the piece has exactly the range's length
                    // each frame lasts from its own time to the next one's, so the rounding of the times does not add up over the frames
                    let startTick = tick(target)
                    let endTick = k == count - 1 ? tick(range.duration.seconds) : tick(Double(k + 1) * frameSeconds)
                    let span = CMTime(value: max(endTick - startTick, 1), timescale: CMTimeScale(ticks))
                    var timing = CMSampleTimingInfo(duration: span, presentationTimeStamp: CMTime(value: startTick, timescale: CMTimeScale(ticks)), decodeTimeStamp: .invalid)
                    var copy: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: picture, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
                    if let copy {
                        guard input.append(copy) else { input.markAsFinished(); done.resume(); return }
                        written += 1; onFrame?()
                    }
                    k += 1
                }
            }
        }
        }
        try Renderer.stopIfCancelled(reader: reader, writer: writer, url: url)
        writer.endSession(atSourceTime: range.duration)
        await writer.finishWriting()
        if reader.status == .failed { throw reader.error ?? CoreError(tr("Couldn't read the video to re-encode.", "재인코딩할 영상을 읽지 못했습니다.")) }
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Re-encoding failed.", "재인코딩에 실패했습니다.")) }
        guard written > 0 else { throw CoreError(tr("Re-encoding produced no frames.", "재인코딩 결과에 프레임이 없습니다.")) }
        debugLog("grid: wanted \(count) frames, wrote \(written)")
        return written
    }

    /// Called once per written frame by every render started inside `$frameTick.withValue` (export progress).
    @TaskLocal static var frameTick: (@Sendable () -> Void)?
    /// Called with the frames of a render attempt that is thrown away (a quality retry re-encodes them).
    @TaskLocal static var frameUntick: (@Sendable (Int) -> Void)?

    final class FrameCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        private let tick = Reencoder.frameTick          // captured where the render starts (a task), called from its queues
        func increment() { lock.lock(); value += 1; lock.unlock(); tick?() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }
}


/// The hardware encoder's speed settings. They live in the encoder core shared with BOKKI Encoder and FINALiER
/// (`BokkiEncoderCore.EncoderPerformanceHints`); this only decides whether to use them. They change how the re-encoded
/// stretches are encoded; copied stretches never pass through an encoder. `BOKKI_ENCODE=quality` in the environment
/// turns them off (A/B measurement).
enum EncoderEngineHints {
    static var fast: Bool { ProcessInfo.processInfo.environment["BOKKI_ENCODE"] != "quality" }

    /// Adds the hints to an `AVVideoCompressionPropertiesKey` dictionary (the writer hands VideoToolbox keys through).
    static func apply(to compression: inout [String: Any], sourceFrameCount: Int?) {
        guard fast else { return }
        EncoderPerformanceHints.apply(to: &compression, sourceFrameCount: sourceFrameCount)
    }
}

/// Encoder settings that mirror the source video: codec, size, frame rate, colour, bit depth, high bitrate.
struct VideoEncoderConfig {
    var settings: [String: Any]
    var pixelFormat: OSType
    var transform: CGAffineTransform
    var timescale: Int32
    var tenBit: Bool

    /// - Parameter sourceFrameCount: the frames this render will write, when known up front (an encoder hint).
    static func make(for video: AVAssetTrack, format: CMFormatDescription, bitrateScale: Double, output: OutputSpec? = nil, sourceFrameCount: Int? = nil) async throws -> VideoEncoderConfig {
        let referenceSize = try await video.load(.naturalSize)
        let size = output?.size ?? referenceSize
        let sourceTransform = try await video.load(.preferredTransform)
        let transform = output == nil ? sourceTransform : CGAffineTransform.identity
        let fps = try await video.load(.nominalFrameRate)
        let sourceRate = try await video.load(.estimatedDataRate)
        let timescale = try await video.load(.naturalTimeScale)

        let subtype = CMFormatDescriptionGetMediaSubType(format)
        let codec: AVVideoCodecType
        switch fourCC(subtype) {
        case "hvc1", "hev1": codec = .hevc
        case "avc1": codec = .h264
        default: throw CoreError(tr("Re-encoding \(fourCC(subtype)) video isn't supported.", "\(fourCC(subtype)) 영상의 재인코딩은 지원하지 않습니다."))
        }
        func ext(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(format, extensionKey: key) as? String }
        let bits = (CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int) ?? 8
        let transfer = ext(kCMFormatDescriptionExtension_TransferFunction) ?? ""
        let tenBit = codec == .hevc && EncoderProfile.needsTenBit(bitsPerComponent: bits, transferFunction: transfer)

        // a chosen canvas or preset sets the bitrate by picture size: bits per pixel per frame, or the reference's rate scaled with the pixels
        var bitrate = max(Double(sourceRate), 8_000_000)
        if let output {
            let pixels = Double(output.width * output.height)
            if let bpp = output.bitsPerPixel { bitrate = pixels * Double(fps > 0 ? fps : 30) * bpp }
            else { bitrate = max(Double(sourceRate) * pixels / max(Double(referenceSize.width * referenceSize.height), 1), 2_000_000) }
        }
        // BOKKI_BITRATE_SCALE multiplies the bitrate (calibration of the quality floor only; unset in normal use)
        let calibration = Double(ProcessInfo.processInfo.environment["BOKKI_BITRATE_SCALE"] ?? "") ?? 1
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(bitrate * bitrateScale * calibration),
            AVVideoAllowFrameReorderingKey: false,
            AVVideoMaxKeyFrameIntervalKey: 600,
        ]
        if fps > 0 { compression[AVVideoExpectedSourceFrameRateKey] = Int(fps.rounded()) }
        EncoderEngineHints.apply(to: &compression, sourceFrameCount: sourceFrameCount)
        compression[AVVideoProfileLevelKey] = EncoderProfile.profileLevel(codec: codec == .hevc ? .hevc : .h264, tenBit: tenBit)
        var settings: [String: Any] = [
            AVVideoCodecKey: codec, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: compression,
        ]
        if let p = ext(kCMFormatDescriptionExtension_ColorPrimaries), let t = ext(kCMFormatDescriptionExtension_TransferFunction), let m = ext(kCMFormatDescriptionExtension_YCbCrMatrix) {
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: p, AVVideoTransferFunctionKey: t, AVVideoYCbCrMatrixKey: m]
        }
        return VideoEncoderConfig(
            settings: settings,
            pixelFormat: tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            transform: transform, timescale: timescale, tenBit: tenBit
        )
    }

    /// - Parameter timescale: the media timescale to write with (the source's by default; a sped-up render needs a finer one).
    func makeInput(timescale: Int32? = nil) -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let scale = timescale ?? self.timescale
        if scale > 0 { input.mediaTimeScale = scale }
        return input
    }

    /// A timescale fine enough for frames `speed` times closer together than the source's: an iPhone file counts in 600 ticks
    /// a second (10 per 60 fps frame), so a 16× cut's frames are 0.6 tick apart and the writer, rounding to whole ticks, drops
    /// every frame whose time repeats the previous one (a 16× cut came back with a quarter of its frames). The composition
    /// track and the writer input both get this scale.
    func fineTimescale(speed: Double) -> Int32 {
        guard speed > 1 else { return timescale }
        let factor = Int32(min(max(speed.rounded(.up), 2), 64))
        return min(max(timescale, 600) * factor, 1_000_000)
    }
}
