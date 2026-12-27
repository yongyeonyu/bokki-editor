import AVFoundation
import CoreMedia
import BOKKICore
import Foundation

#if canImport(TaptionFFmpegDecodeBridge)

/// Turns a file only the FFmpeg bridge can read into a plain H.264 MP4 that the rest of the editor (AVFoundation
/// from end to end) can open, cut and export. The picture is decoded to BGRA, the sound to 16-bit PCM, and both are
/// written into one file; nothing else about the source is kept.
enum VideoNormalizer {
    /// H.264 at about 0.1 bit per pixel per frame, inside a range that stays sensible for phone footage.
    private static func bitrate(width: Int, height: Int, frameRate: Double) -> Int {
        let fps = frameRate > 0 ? frameRate : 30
        let wanted = Double(width * height) * fps * 0.1
        return Int(min(max(wanted, 2_000_000), 20_000_000))
    }

    static func normalize(_ source: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try normalizeSynchronously(source, to: destination, progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    private static func normalizeSynchronously(_ source: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        guard let video = FFmpegDecodeBridge.probeVideo(source) else {
            throw FFmpegDecodeBridge.BridgeError.open(tr("the picture could not be inspected", "영상 정보를 읽지 못했습니다"))
        }
        // H.264 and NV12/BGRA both need even dimensions
        let width = video.width - (video.width % 2)
        let height = video.height - (video.height % 2)
        guard width > 1, height > 1 else { throw FFmpegDecodeBridge.BridgeError.noFrames }

        let audio = FFmpegDecodeBridge.probeAudio(source)
        try? FileManager.default.removeItem(at: destination)

        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        // Putting the index at the front means the writer rewrites the whole file at the end: worth it for a clip,
        // minutes of copying for a long film, which Photos does not need.
        writer.shouldOptimizeForNetworkUse = video.duration < 600

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate(width: width, height: height, frameRate: video.frameRate),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(videoInput) else { throw FFmpegDecodeBridge.BridgeError.open(tr("the video track could not be added", "영상 트랙을 만들지 못했습니다")) }
        writer.add(videoInput)

        // The probe only opens the stream: it never decodes, so its sample count is always 0. Ask for one chunk to
        // find out whether the file really carries sound, instead of writing an empty audio track.
        var hasAudio = false
        if let audio, audio.channelCount > 0 {
            try? FFmpegDecodeBridge.decodeAudio(source) { _ in hasAudio = true; return false }
        }

        var audioInput: AVAssetWriterInput?
        if hasAudio, let audio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channelCount,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) { writer.add(input); audioInput = input }
        }

        guard writer.startWriting() else {
            throw FFmpegDecodeBridge.BridgeError.open(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        var audioPass: AudioPass?
        // A thrown decoder error must also release the audio thread before the caller removes its workspace.
        defer {
            if writer.status == .writing { writer.cancelWriting() }
            audioPass?.wait()
        }

        // MARK: audio
        // The writer interleaves the two tracks, so it stops accepting picture once it has a couple of seconds of
        // video that has no sound to go with it — a long film would sit there for ever. The sound is therefore
        // written on its own thread while the picture is still being decoded, instead of after it.
        if let audioInput, let audio {
            audioPass = AudioPass(writer: writer, input: audioInput, sampleRate: audio.sampleRate)
            audioPass?.start(source: source)
        }

        // MARK: video
        // The adaptor's pool hands back a recycled buffer instead of a fresh allocation per frame, which keeps a
        // feature-length conversion flat in memory instead of pushing the allocator hard for an hour.
        let pool = adaptor.pixelBufferPool
        let total = max(video.frameCount, Int(video.duration * (video.frameRate > 0 ? video.frameRate : 30)), 1)
        var written = 0
        var failure: Error?
        try FFmpegDecodeBridge.decodeVideo(source) { frame in
            if Task.isCancelled { return false }
            while !videoInput.isReadyForMoreMediaData {
                if Task.isCancelled || writer.status != .writing { return false }
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard let buffer = pixelBuffer(from: pool, width: width, height: height) else { failure = FFmpegDecodeBridge.BridgeError.open(tr("a frame buffer could not be made", "프레임 버퍼를 만들지 못했습니다")); return false }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let destinationRow = CVPixelBufferGetBytesPerRow(buffer)
                let rows = min(frame.height, height)
                for row in 0..<rows {
                    memcpy(base.advanced(by: row * destinationRow),
                           frame.bytes.advanced(by: row * frame.bytesPerRow),
                           min(frame.bytesPerRow, destinationRow))
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let time = CMTime(seconds: max(frame.seconds, 0), preferredTimescale: 600)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                failure = writer.error ?? FFmpegDecodeBridge.BridgeError.open("append failed")
                return false
            }
            written += 1
            if written % 5 == 0 { progress(min(Double(written) / Double(total), 0.95)) }
            return true
        }
        try Task.checkCancellation()
        if let failure { throw failure }
        guard written > 0 else { throw FFmpegDecodeBridge.BridgeError.noFrames }
        videoInput.markAsFinished()
        progress(0.95)

        // MARK: audio — wait for the pass started above
        if let pass = audioPass {
            try pass.waitUntilFinished()
            audioPass = nil
            if let failure = pass.failure { throw failure }
        }

        try Task.checkCancellation()
        progress(0.98)
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw FFmpegDecodeBridge.BridgeError.open(writer.error?.localizedDescription ?? "finishWriting failed")
        }
        progress(1)
        return destination
    }

    /// A BGRA frame buffer of the writer's size, taken from the adaptor's pool when there is one.
    private static func pixelBuffer(from pool: CVPixelBufferPool?, width: Int, height: Int) -> CVPixelBuffer? {
        if let pool {
            var pooled: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pooled) == kCVReturnSuccess, let pooled {
                return pooled
            }
        }
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        return buffer
    }

    /// Interleaved 16-bit PCM into a sample buffer the AAC encoder input accepts.
    private static func sampleBuffer(_ samples: FFmpegDecodeBridge.Samples, sampleRate: Int) -> CMSampleBuffer? {
        let channels = max(samples.channelCount, 1)
        let frames = samples.count / channels
        guard frames > 0 else { return nil }

        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(2 * channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(2 * channels),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
              let format else { return nil }

        let bytes = frames * channels * 2
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        guard CMBlockBufferAssureBlockMemory(block) == noErr else { return nil }
        let copied = CMBlockBufferReplaceDataBytes(with: UnsafeRawPointer(samples.data), blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        guard copied == noErr else { return nil }

        var sample: CMSampleBuffer?
        let time = CMTime(seconds: max(samples.seconds, 0), preferredTimescale: 600)
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                        sampleCount: frames, sampleTimingEntryCount: 1,
                                        sampleTimingArray: [CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
                                                                               presentationTimeStamp: time, decodeTimeStamp: .invalid)],
                                        sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr
        else { return nil }
        return sample
    }

    /// Writes the sound track on a thread of its own, at the same time as the picture is decoded.
    ///
    /// `AVAssetWriter` interleaves the tracks it is given: once it holds a second or two of picture that has no
    /// sound to go with it, it stops accepting frames until the sound arrives. Writing the whole picture first and
    /// the whole sound afterwards therefore deadlocks on anything longer than a couple of seconds — a long film
    /// simply stops at 2 seconds with an empty file. Both passes run at once so the writer always has both.
    private final class AudioPass: @unchecked Sendable {
        private let writer: AVAssetWriter
        private let input: AVAssetWriterInput
        private let sampleRate: Int
        private let finished = DispatchSemaphore(value: 0)
        var failure: Error?

        init(writer: AVAssetWriter, input: AVAssetWriterInput, sampleRate: Int) {
            self.writer = writer
            self.input = input
            self.sampleRate = sampleRate
        }

        func start(source: URL) {
            Thread.detachNewThread { [self] in
                defer { finished.signal() }
                do {
                    try FFmpegDecodeBridge.decodeAudio(source) { [self] samples in
                        guard writer.status == .writing else { return false }
                        while !input.isReadyForMoreMediaData {
                            if writer.status != .writing { return false }
                            Thread.sleep(forTimeInterval: 0.002)
                        }
                        guard let buffer = VideoNormalizer.sampleBuffer(samples, sampleRate: sampleRate) else { return true }
                        guard input.append(buffer) else {
                            failure = writer.error ?? FFmpegDecodeBridge.BridgeError.open("audio append failed")
                            return false
                        }
                        return true
                    }
                } catch {
                    // a file whose sound cannot be decoded still makes a usable silent clip
                    failure = nil
                }
                if writer.status == .writing { input.markAsFinished() }
            }
        }

        /// Blocks until the sound track is written.
        func wait() { finished.wait() }

        func waitUntilFinished() throws {
            while finished.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
                try Task.checkCancellation()
            }
        }
    }
}
#endif
