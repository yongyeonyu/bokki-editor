import AVFoundation

/// Renders segments that cannot be copied: speed changes (picture and sound are retimed, pitch preserved)
/// and volume changes (only the sound is re-encoded; the picture stays a copy elsewhere).
public enum Renderer {
    public struct Info: Sendable {
        public var frames: Int
        public var hasAudio: Bool
        /// Audio tracks beyond the first (e.g. spatial audio next to stereo) that were not carried into the render.
        public var skippedAudioTracks: Int
    }

    /// Which of `count` source frames a segment at `speed` keeps. Slowing down keeps every frame (the frame rate
    /// drops); speeding up keeps about one frame per `speed` so a 4K 60 fps clip at 4x does not become 240 fps.
    static func keptIndex(_ n: Int, speed: Double) -> Int {
        speed > 1 ? Int((Double(n) * speed).rounded()) : n
    }

    /// Video + audio of `segment` (speed and volume applied) in one intermediate movie that starts at time zero.
    public static func renderSegment(
        asset: AVAsset,
        segment: CutSegment,
        to url: URL,
        bitrateScale: Double
    ) async throws -> Info {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to render.", "렌더링할 영상 트랙이 없습니다."))
        }
        let config = try await VideoEncoderConfig.make(for: video, format: format, bitrateScale: bitrateScale)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var sourceAudio = try await decodableAudioTrack(in: audioTracks)
        if sourceAudio != nil, let sound = try await FrameGrid.soundRange(of: asset) {
            let overlap = segment.range.intersection(sound)
            if overlap.isEmpty || overlap.duration.seconds < 0.001 { sourceAudio = nil }   // the sound ended before this cut
        }

        // Retime on a composition so the reader hands out frames and sound already at the new speed.
        let composition = AVMutableComposition()
        guard let cv = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the render.", "렌더링을 준비하지 못했습니다."))
        }
        try cv.insertTimeRange(segment.range, of: video, at: .zero)
        cv.preferredTransform = config.transform
        var ca: AVMutableCompositionTrack?
        if let sourceAudio, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try track.insertTimeRange(segment.range, of: sourceAudio, at: .zero)
            ca = track
        }
        if segment.speed != 1 {
            let whole = CMTimeRange(start: .zero, duration: segment.sourceDuration)
            cv.scaleTimeRange(whole, toDuration: segment.duration)
            ca?.scaleTimeRange(whole, toDuration: segment.duration)
        }

        let reader = try AVAssetReader(asset: composition)
        let videoOut = AVAssetReaderTrackOutput(track: cv, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
        reader.add(videoOut)
        var audioOut: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        if let ca, let sourceAudio {
            let (pcm, aac) = try await audioSettings(for: sourceAudio)
            let out = AVAssetReaderAudioMixOutput(audioTracks: [ca], audioSettings: pcm)
            out.audioTimePitchAlgorithm = ProcessInfo.processInfo.environment["BOKKI_PITCH"] == "time" ? .timeDomain : .spectral          // keep the voice's pitch when the speed changes
            if segment.volume != 1 { out.audioMix = volumeMix(for: ca, volume: segment.volume) }
            reader.add(out)
            audioOut = out
            audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
        }

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoIn = config.makeInput()
        writer.add(videoIn)
        if let audioInput { audioInput.expectsMediaDataInRealTime = false; writer.add(audioInput) }
        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start rendering.", "렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)

        let counter = Reencoder.FrameCounter()
        let speed = segment.speed
        var pairs: [(AVAssetWriterInput, AVAssetReaderOutput)] = [(videoIn, videoOut)]
        if let audioInput, let audioOut { pairs.append((audioInput, audioOut)) }
        var keep: (@Sendable (Int, Int) -> Bool)?
        if speed > 1 {
            keep = { @Sendable (index: Int, next: Int) -> Bool in
                return index == Renderer.keptIndex(next, speed: speed)
            }
        }
        await pump(pairs: pairs, videoInput: videoIn, counter: counter, keepVideo: keep, holdLastVideoFrameUntil: segment.duration)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        writer.endSession(atSourceTime: segment.duration)   // a frame held to the end of the cut keeps its full length
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Rendering failed.", "렌더링에 실패했습니다.")) }
        guard counter.count > 0 else { throw CoreError(tr("Rendering produced no frames.", "렌더링 결과에 프레임이 없습니다.")) }
        return Info(frames: counter.count, hasAudio: audioInput != nil, skippedAudioTracks: max(audioTracks.count - 1, 0))
    }

    /// Only the sound of `range`, at `volume`, as an AAC movie that starts at time zero (the picture is copied elsewhere).
    public static func renderAudio(asset: AVAsset, range: CMTimeRange, volume: Double, to url: URL) async throws {
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let source = try await decodableAudioTrack(in: audioTracks) else {
            throw CoreError(tr("This video's sound can't be re-encoded.", "이 영상의 소리는 재인코딩할 수 없습니다."))
        }
        let composition = AVMutableComposition()
        guard let ca = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the audio render.", "오디오 렌더링을 준비하지 못했습니다."))
        }
        try ca.insertTimeRange(range, of: source, at: .zero)

        let (pcm, aac) = try await audioSettings(for: source)
        let reader = try AVAssetReader(asset: composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: [ca], audioSettings: pcm)
        if volume != 1 { out.audioMix = volumeMix(for: ca, volume: volume) }
        reader.add(out)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? CoreError(tr("Couldn't start the audio render.", "오디오 렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        await pump(pairs: [(input, out)], videoInput: nil, counter: Reencoder.FrameCounter(), keepVideo: nil)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the sound.", "소리를 읽지 못했습니다.")) }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Audio rendering failed.", "오디오 렌더링에 실패했습니다.")) }
    }

    // MARK: - Helpers

    /// The first audio track that can be decoded to PCM (AAC, PCM, ...). Spatial `apac` tracks cannot be re-encoded.
    static func decodableAudioTrack(in tracks: [AVAssetTrack]) async throws -> AVAssetTrack? {
        for track in tracks {
            guard let format = try await track.load(.formatDescriptions).first,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { continue }
            let id = asbd.mFormatID
            if id == kAudioFormatMPEG4AAC || id == kAudioFormatLinearPCM || id == kAudioFormatMPEGLayer3 || id == kAudioFormatAppleLossless { return track }
        }
        return nil
    }

    /// PCM read settings and AAC write settings that keep the source's sample rate and channel count.
    static func audioSettings(for track: AVAssetTrack) async throws -> ([String: Any], [String: Any]) {
        guard let format = try await track.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else {
            throw CoreError(tr("Unreadable audio format.", "읽을 수 없는 오디오 형식입니다."))
        }
        let channels = min(max(Int(asbd.mChannelsPerFrame), 1), 2)
        let rate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000
        let pcm = CutVerifier.pcmSettings(sampleRate: rate, channels: channels)
        let sourceBitrate = Int(try await track.load(.estimatedDataRate))
        let aac: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            // AAC accepts only a range per channel; a PCM source reports megabits that AAC would refuse
            AVEncoderBitRateKey: min(max(sourceBitrate, 128_000 * channels / 2), 160_000 * channels),
        ]
        return (pcm, aac)
    }

    static func volumeMix(for track: AVAssetTrack, volume: Double) -> AVAudioMix {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.setVolume(Float(volume), at: .zero)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    /// Feeds every output into its input on its own queue and returns when all are finished.
    /// A copy of `sample` whose duration runs to `end` (never shorter than before): the last picture of a cut stays
    /// on screen until the cut ends, as it does in the source (screen recordings hold a frame for seconds).
    static func holding(_ sample: CMSampleBuffer, until end: CMTime) -> CMSampleBuffer {
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return sample }
        let wanted = CMTimeSubtract(end, timing.presentationTimeStamp)
        guard CMTimeCompare(wanted, timing.duration.isValid ? timing.duration : .zero) > 0 else { return sample }
        timing.duration = wanted
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
        return copy ?? sample
    }

    /// `keepVideo(sourceIndex, nextOutputIndex)` decides which video frames are written (nil = all).
    /// `holdLastVideoFrameUntil` stretches the last video frame to that time.
    private static func pump(pairs: [(AVAssetWriterInput, AVAssetReaderOutput)], videoInput: AVAssetWriterInput?, counter: Reencoder.FrameCounter,
                             keepVideo: (@Sendable (Int, Int) -> Bool)?, holdLastVideoFrameUntil: CMTime? = nil) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for (input, output) in pairs {
                group.enter()
                var sourceIndex = 0, written = 0
                var held: CMSampleBuffer?
                var ended = false
                let isVideo = input === videoInput
                input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.render.\(input.mediaType.rawValue)")) {
                    while input.isReadyForMoreMediaData {
                        if ended {   // the held last frame was waiting for room
                            if let last = held, let end = holdLastVideoFrameUntil { if input.append(holding(last, until: end)) { counter.increment() } }
                            held = nil; input.markAsFinished(); group.leave(); return
                        }
                        guard let sample = output.copyNextSampleBuffer() else {
                            if isVideo, held != nil, holdLastVideoFrameUntil != nil { ended = true; continue }
                            input.markAsFinished(); group.leave(); return
                        }
                        guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                        if isVideo, let keepVideo {
                            defer { sourceIndex += 1 }
                            guard keepVideo(sourceIndex, written) else { continue }
                            written += 1
                        }
                        if isVideo, holdLastVideoFrameUntil != nil {
                            if let previous = held, input.append(previous) { counter.increment() }
                            held = sample
                        } else if input.append(sample), isVideo { counter.increment() }
                    }
                }
            }
            group.notify(queue: .global()) { done.resume() }
        }
    }
}
