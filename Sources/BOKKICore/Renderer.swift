import AVFoundation

/// Renders segments that cannot be copied: speed changes (picture and sound are retimed, pitch preserved)
/// and volume changes (only the sound is re-encoded; the picture stays a copy elsewhere).
/// The format every clip of a re-encoded join is brought to: the first clip's codec, color, stored size,
/// rotation and frame rate, and its sound's sample rate and channel count.
struct ConformTarget {
    var video: AVAssetTrack
    var format: CMFormatDescription
    var storedSize: CGSize
    var transform: CGAffineTransform
    var frameDuration: CMTime
    var audioRate: Double
    var audioChannels: Int
    var hasAudio: Bool
    /// The reference's first audio track: rendered sound is written in ITS format (LPCM stays LPCM, AAC stays AAC), so the
    /// output track never mixes two sound formats.
    var audioTrack: AVAssetTrack?
    /// Set when the user chose a canvas or preset: the frame is this size (not the reference clip's) and the pictures fill it or fit in it.
    var output: OutputSpec?

    static func make(asset: AVAsset, output: OutputSpec? = nil) async throws -> ConformTarget {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to match.", "기준 영상 트랙이 없습니다."))
        }
        var fps = Double(try await video.load(.nominalFrameRate))
        if let chosen = output?.frameRate { fps = chosen }
        var rate = 48_000.0, channels = 2, hasAudio = false
        var audioTrack: AVAssetTrack?
        if let audio = try await asset.loadTracks(withMediaType: .audio).first, let f = try await audio.load(.formatDescriptions).first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
            rate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000
            channels = min(max(Int(asbd.mChannelsPerFrame), 1), 2)
            hasAudio = true
            audioTrack = audio
        }
        let storedSize: CGSize, transform: CGAffineTransform
        if let output { storedSize = output.size; transform = .identity }
        else { storedSize = try await video.load(.naturalSize); transform = try await video.load(.preferredTransform) }
        return ConformTarget(video: video, format: format, storedSize: storedSize,
                             transform: transform,
                             frameDuration: Self.frameDuration(fps: fps), audioRate: rate, audioChannels: channels, hasAudio: hasAudio, audioTrack: audioTrack, output: output)
    }

    /// 29.97 -> 1001/30000 and so on; anything else to the nearest millisecond-ish rational.
    /// The CLOSEST standard rate wins: 30 and 29.97 are both within 0.2 % of each other, and taking the first match
    /// used to render 30 fps material at 29.97, a drift of a frame every 33 s.
    static func frameDuration(fps: Double) -> CMTime {
        guard fps > 1 else { return CMTime(value: 1, timescale: 30) }
        let standard = [(1001, 24000), (1001, 30000), (1001, 60000), (1001, 120000), (1, 24), (1, 25), (1, 30), (1, 48), (1, 50), (1, 60), (1, 120), (1, 240)]
        if let (v, t) = standard.min(by: { abs(fps - Double($0.1) / Double($0.0)) < abs(fps - Double($1.1) / Double($1.0)) }),
           abs(fps - Double(t) / Double(v)) < 0.002 * fps {
            return CMTime(value: CMTimeValue(v), timescale: CMTimeScale(t))
        }
        return CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
    }

    /// Where a source's stored pixels must go so that, shown with the first clip's rotation, the picture fits
    /// the first clip's display size (scaled to fit, centred, black bars where the shapes differ).
    func layerTransform(forSource natural: CGSize, transform sourceTransform: CGAffineTransform) -> CGAffineTransform {
        JoinLayout.transform(naturalSize: natural, preferredTransform: sourceTransform, targetNaturalSize: storedSize, targetTransform: transform, fill: output?.fit == .fill)
    }
}

/// How a clip is placed in the frame of the first clip of a join (used by the export and by the editor's preview,
/// so both show the same picture).
public enum JoinLayout {
    /// The layer transform for a clip's stored pixels: shown with the first clip's rotation, scaled to fit its
    /// display size and centred, with black bars where the shapes differ.
    public static func transform(naturalSize natural: CGSize, preferredTransform sourceTransform: CGAffineTransform,
                                 targetNaturalSize storedSize: CGSize, targetTransform transform: CGAffineTransform, fill: Bool = false) -> CGAffineTransform {
        let sourceRect = CGRect(origin: .zero, size: natural).applying(sourceTransform)
        let targetRect = CGRect(origin: .zero, size: storedSize).applying(transform)
        let ratios = (targetRect.width / sourceRect.width, targetRect.height / sourceRect.height)
        let scale = fill ? max(ratios.0, ratios.1) : min(ratios.0, ratios.1)
        let dx = (targetRect.width - sourceRect.width * scale) / 2, dy = (targetRect.height - sourceRect.height * scale) / 2
        return sourceTransform
            .concatenating(CGAffineTransform(translationX: -sourceRect.minX, y: -sourceRect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: dx, y: dy))
            .concatenating(CGAffineTransform(translationX: targetRect.minX, y: targetRect.minY))
            .concatenating(transform.inverted())
    }
}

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

    /// How many of `count` source frames a segment at `speed` keeps (the frames it writes).
    static func keptCount(_ count: Int, speed: Double) -> Int {
        guard speed > 1 else { return count }
        var n = 0
        while keptIndex(n, speed: speed) < count { n += 1 }
        return n
    }

    /// Video + audio of `segment` (speed and volume applied) in one intermediate movie that starts at time zero.
    static func renderSegment(
        asset: AVAsset,
        segment: CutSegment,
        to url: URL,
        bitrateScale: Double,
        conform: ConformTarget? = nil,
        captureVideo: (@Sendable (Int, CVPixelBuffer) -> Void)? = nil
    ) async throws -> Info {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to render.", "렌더링할 영상 트랙이 없습니다."))
        }
        let config = try await VideoEncoderConfig.make(for: conform?.video ?? video, format: conform?.format ?? format, bitrateScale: bitrateScale, output: conform?.output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var sourceAudio = try await decodableAudioTrack(in: audioTracks)
        // Where the rendered sound must stop, in output time: the source's sound may end before the cut does (a screen
        // recording whose microphone stopped early). The mix output would otherwise fill the rest with silence samples.
        var soundEnd = segment.duration
        if sourceAudio != nil, let sound = try await FrameGrid.soundRange(of: asset) {
            let overlap = segment.range.intersection(sound)
            if overlap.isEmpty || overlap.duration.seconds < 0.001 { sourceAudio = nil }   // the sound ended before this cut
            else if CMTimeCompare(overlap.end, segment.range.end) < 0 {
                let covered = CMTimeSubtract(overlap.end, segment.range.start)
                // on a whole movie tick (1/600 s), rounded up and padded: the exporter stores edits in ticks, and a sound
                // that ended between ticks would pull every later cut's sound one tick early
                soundEnd = CMTimeMinimum(CMTimeConvertScale(segment.speed == 1 ? covered : retimedLength(covered, speed: segment.speed), timescale: 600, method: .roundTowardPositiveInfinity), segment.duration)
            }
        }

        // Retime on a composition so the reader hands out frames and sound already at the new speed.
        let composition = AVMutableComposition()
        guard let cv = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the render.", "렌더링을 준비하지 못했습니다."))
        }
        try cv.insertTimeRange(segment.range, of: video, at: .zero)
        if conform == nil { cv.preferredTransform = config.transform }
        let fine = config.fineTimescale(speed: segment.speed)
        if segment.speed > 1 { cv.naturalTimeScale = fine }
        var ca: AVMutableCompositionTrack?
        if let sourceAudio, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            // The reader hands out whole compressed packets: asked for exactly the cut, it can drop the last partial one (33 ms
            // short on a 44.1 kHz AAC clip). A plain-speed render reads a little past the cut, as far as the source has sound;
            // `trimAudioAt` below cuts the sound to the exact length.
            var audioRange = segment.range
            if segment.speed == 1, let sound = try await FrameGrid.soundRange(of: asset) {
                let end = CMTimeMinimum(CMTimeAdd(segment.range.end, CMTime(seconds: 0.1, preferredTimescale: 600)), sound.end)
                if CMTimeCompare(end, segment.range.end) > 0 { audioRange = CMTimeRange(start: segment.range.start, end: end) }
            }
            try track.insertTimeRange(audioRange, of: sourceAudio, at: .zero)
            ca = track
        }
        // A retimed picture is NOT scaled on the composition when the frames are passed through as they are: the composition
        // hands out the scaled times rounded to its own ticks (600 a second on an iPhone file), so a 16× cut's frames, 0.6 tick
        // apart, came out with repeated times and iOS dropped three quarters of them. The frames are read at their source
        // times instead and re-stamped below (`retime`) on a fine scale. A conformed render resamples through the video
        // compositor at the target frame rate, whose times are whole ticks, so it keeps the scaled composition.
        var retime: (@Sendable (CMSampleBuffer) -> CMSampleBuffer?)?
        if segment.speed != 1 {
            let whole = CMTimeRange(start: .zero, duration: segment.sourceDuration)
            if conform != nil { cv.scaleTimeRange(whole, toDuration: segment.duration) }
            ca?.scaleTimeRange(whole, toDuration: segment.duration)
            if conform == nil {
                // whole-number arithmetic on the source's own ticks: a frame at source tick t lands at t × (rendered length ÷
                // source length), both lengths in ticks, then expressed on the fine scale — no seconds, no rounding drift
                let out = segment.duration.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                let src = segment.sourceDuration.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                retime = { sample in
                    var timing = CMSampleTimingInfo()
                    CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
                    func scaled(_ t: CMTime) -> CMTime {
                        let fine = t.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                        return CMTime(value: fine.value * out.value / max(src.value, 1), timescale: Renderer.retimedTimescale)
                    }
                    timing.presentationTimeStamp = scaled(timing.presentationTimeStamp)
                    if timing.duration.isValid { timing.duration = scaled(timing.duration) }
                    timing.decodeTimeStamp = .invalid
                    var copy: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
                    return copy
                }
            }
        }

        let reader = try AVAssetReader(asset: composition)
        let videoOut: AVAssetReaderOutput
        if let conform {
            // The video composition resamples to the first clip's frame rate and places the picture in its frame.
            let natural = try await video.load(.naturalSize), sourceTransform = try await video.load(.preferredTransform)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: cv)
            layer.setTransform(conform.layerTransform(forSource: natural, transform: sourceTransform), at: .zero)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
            instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
            instruction.layerInstructions = [layer]
            let vc = AVMutableVideoComposition()
            vc.renderSize = conform.storedSize
            vc.frameDuration = conform.frameDuration
            vc.instructions = [instruction]
            if let p = CMFormatDescriptionGetExtension(conform.format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String,
               let t = CMFormatDescriptionGetExtension(conform.format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
               let m = CMFormatDescriptionGetExtension(conform.format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String {
                vc.colorPrimaries = p; vc.colorTransferFunction = t; vc.colorYCbCrMatrix = m
            }
            let out = AVAssetReaderVideoCompositionOutput(videoTracks: [cv], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
            out.videoComposition = vc
            videoOut = out
        } else {
            videoOut = AVAssetReaderTrackOutput(track: cv, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
        }
        reader.add(videoOut)
        var audioOut: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        if let ca, let sourceAudio {
            var (pcm, write) = try await audioSettings(for: sourceAudio)
            var gain = segment.volume
            if let conform, conform.hasAudio, let reference = conform.audioTrack {   // sound is brought to the reference clip's format, rate and channels
                pcm = CutVerifier.pcmSettings(sampleRate: conform.audioRate, channels: conform.audioChannels)
                write = try await audioSettings(for: reference).1
                // The mixer folds stereo into mono as (L + R) / sqrt 2, which makes a mono-ish stereo recording 3 dB louder
                // than its neighbours; (L + R) / 2 keeps the loudness, so each channel is scaled by 1 / sqrt 2 first.
                if conform.audioChannels < (try await channelCount(of: sourceAudio)) { gain *= 0.5.squareRoot() }
            }
            let out = AVAssetReaderAudioMixOutput(audioTracks: [ca], audioSettings: pcm)
            out.audioTimePitchAlgorithm = ProcessInfo.processInfo.environment["BOKKI_PITCH"] == "time" ? .timeDomain : .spectral          // keep the voice's pitch when the speed changes
            if gain != 1 || segment.fadeIn > 0 || segment.fadeOut > 0 {
                out.audioMix = volumeMix(for: ca, volume: gain, fadeIn: segment.fadeIn, fadeOut: segment.fadeOut, duration: segment.duration)
            }
            reader.add(out)
            audioOut = out
            audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
        }

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoIn = config.makeInput(timescale: retime != nil ? Renderer.retimedTimescale : fine)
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
        if speed > 1, conform == nil {   // a conformed render is already resampled to the target frame rate
            keep = { @Sendable (index: Int, next: Int) -> Bool in
                return index == Renderer.keptIndex(next, speed: speed)
            }
        }
        // The sound must run to the very end of the cut: a resampled (conformed) render can come out a few samples
        // short, and a shortfall under one movie tick (1/600 s) would pull every later cut's sound one tick early.
        await pump(pairs: pairs, videoInput: videoIn, counter: counter, keepVideo: keep, retimeVideo: retime, captureVideo: captureVideo,
                   holdLastVideoFrameUntil: segment.duration, padAudioUntil: soundEnd, trimAudioAt: soundEnd)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        writer.endSession(atSourceTime: segment.duration)   // a frame held to the end of the cut keeps its full length
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Rendering failed.", "렌더링에 실패했습니다.")) }
        guard counter.count > 0 else { throw CoreError(tr("Rendering produced no frames.", "렌더링 결과에 프레임이 없습니다.")) }
        return Info(frames: counter.count, hasAudio: audioInput != nil, skippedAudioTracks: max(audioTracks.count - 1, 0))
    }

    /// Only the sound of `range`, at `volume`, as an AAC movie that starts at time zero (the picture is copied elsewhere).
    public static func renderAudio(asset: AVAsset, range: CMTimeRange, volume: Double, fadeIn: Double = 0, fadeOut: Double = 0, to url: URL) async throws {
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let source = try await decodableAudioTrack(in: audioTracks) else {
            throw CoreError(tr("This video's sound can't be re-encoded.", "이 영상의 소리는 재인코딩할 수 없습니다."))
        }
        let composition = AVMutableComposition()
        guard let ca = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the audio render.", "오디오 렌더링을 준비하지 못했습니다."))
        }
        try ca.insertTimeRange(range, of: source, at: .zero)
        var soundEnd = range.duration
        if let sound = try await FrameGrid.soundRange(of: asset), CMTimeCompare(sound.end, range.end) < 0 {
            soundEnd = CMTimeMinimum(CMTimeConvertScale(CMTimeMaximum(CMTimeSubtract(sound.end, range.start), .zero), timescale: 600, method: .roundTowardPositiveInfinity), range.duration)
        }

        let (pcm, write) = try await audioSettings(for: source)
        let reader = try AVAssetReader(asset: composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: [ca], audioSettings: pcm)
        if volume != 1 || fadeIn > 0 || fadeOut > 0 { out.audioMix = volumeMix(for: ca, volume: volume, fadeIn: fadeIn, fadeOut: fadeOut, duration: range.duration) }
        reader.add(out)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? CoreError(tr("Couldn't start the audio render.", "오디오 렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        await pump(pairs: [(input, out)], videoInput: nil, counter: Reencoder.FrameCounter(), keepVideo: nil, padAudioUntil: soundEnd, trimAudioAt: soundEnd)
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

    static func channelCount(of track: AVAssetTrack) async throws -> Int {
        guard let format = try await track.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return 2 }
        return min(max(Int(asbd.mChannelsPerFrame), 1), 2)
    }

    /// PCM read settings, and write settings in the track's own format: an LPCM track (a screen recording) is written as
    /// LPCM with the same bit depth and layout, anything else as AAC. Rendered sound that lands in a track copied from
    /// such a source must not bring a second sound format: a passthrough export cannot carry both in one track.
    static func audioSettings(for track: AVAssetTrack) async throws -> ([String: Any], [String: Any]) {
        guard let format = try await track.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else {
            throw CoreError(tr("Unreadable audio format.", "읽을 수 없는 오디오 형식입니다."))
        }
        let channels = min(max(Int(asbd.mChannelsPerFrame), 1), 2)
        let rate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000
        let pcm = CutVerifier.pcmSettings(sampleRate: rate, channels: channels)
        if asbd.mFormatID == kAudioFormatLinearPCM {
            let flags = asbd.mFormatFlags
            let lpcm: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: max(Int(asbd.mBitsPerChannel), 16),
                AVLinearPCMIsFloatKey: flags & kAudioFormatFlagIsFloat != 0,
                AVLinearPCMIsBigEndianKey: flags & kAudioFormatFlagIsBigEndian != 0,
                AVLinearPCMIsNonInterleaved: false,
            ]
            return (pcm, lpcm)
        }
        let sourceBitrate = Int(try await track.load(.estimatedDataRate))
        let aac: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            // AAC accepts only a range per channel; a PCM source reports megabits that AAC would refuse
            AVEncoderBitRateKey: min(max(sourceBitrate, 128_000 * channels / 2), 160_000 * channels),
        ]
        return (pcm, aac)
    }

    /// The gain of a track, with a fade in at the start and a fade out at the end (seconds on the rendered timeline).
    static func volumeMix(for track: AVAssetTrack, volume: Double, fadeIn: Double = 0, fadeOut: Double = 0, duration: CMTime = .invalid) -> AVAudioMix {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.setVolume(Float(volume), at: .zero)
        if duration.isValid, duration.seconds > 0 {
            let limit = duration.seconds / 2                              // the two fades never overlap
            let inLength = CMTime(seconds: min(fadeIn, limit), preferredTimescale: 600)
            let outLength = CMTime(seconds: min(fadeOut, limit), preferredTimescale: 600)
            if inLength.seconds > 0 {
                parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: Float(volume), timeRange: CMTimeRange(start: .zero, duration: inLength))
            }
            if outLength.seconds > 0 {
                parameters.setVolumeRamp(fromStartVolume: Float(volume), toEndVolume: 0, timeRange: CMTimeRange(start: CMTimeSubtract(duration, outLength), duration: outLength))
            }
        }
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

    /// The most a render's sound is padded to reach the cut's end: covers resampling rounding (observed: 16 samples),
    /// never a track that really stops earlier.
    static let maxAudioPad = 0.01

    /// Silent PCM in the same format as the samples before it, from `start` to `end` (nil when nothing is missing).
    static func silence(from start: CMTime, to end: CMTime, format: CMFormatDescription) -> CMSampleBuffer? {
        guard let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee, asbd.mBytesPerFrame > 0,
              asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 else { return nil }   // interleaved PCM only (what the renderer writes)
        let frames = Int((CMTimeSubtract(end, start).seconds * asbd.mSampleRate).rounded(.up))
        guard frames > 0 else { return nil }
        let bytesPerFrame = Int(asbd.mBytesPerFrame), bytes = frames * bytesPerFrame
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block) == kCMBlockBufferNoErr,
              let block, CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)), presentationTimeStamp: start, decodeTimeStamp: .invalid)
        var sizes = [bytesPerFrame]
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: frames,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &sizes, sampleBufferOut: &sample) == noErr
        else { return nil }
        return sample
    }

    /// A copy of a PCM buffer cut off at `end` (nil when nothing of it lies before `end`).
    static func trimmed(_ sample: CMSampleBuffer, at end: CMTime) -> CMSampleBuffer? {
        let start = CMSampleBufferGetPresentationTimeStamp(sample)
        guard CMTimeCompare(start, end) < 0 else { return nil }
        let count = CMSampleBufferGetNumSamples(sample)
        guard count > 1, let format = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee, asbd.mSampleRate > 0 else { return sample }
        let keep = Int((CMTimeSubtract(end, start).seconds * asbd.mSampleRate).rounded())
        guard keep < count else { return sample }
        guard keep > 0 else { return nil }
        var copy: CMSampleBuffer?
        CMSampleBufferCopySampleBufferForRange(allocator: kCFAllocatorDefault, sampleBuffer: sample, sampleRange: CFRangeMake(0, keep), sampleBufferOut: &copy)
        return copy ?? sample
    }

    /// `keepVideo(sourceIndex, nextOutputIndex)` decides which video frames are written (nil = all).
    /// `holdLastVideoFrameUntil` stretches the last video frame to that time; `padAudioUntil` appends silence so the
    /// sound reaches that time when the decoded audio stops a hair short of it; `trimAudioAt` drops sound past that time
    /// (the mix output renders a source's missing tail as silence samples, which the source never had).
    /// The timescale retimed frames are stamped in: fine enough for any speed (1/90000 s), a multiple of the 600 ticks iPhone files use.
    static let retimedTimescale: CMTimeScale = 90000

    static func pump(pairs: [(AVAssetWriterInput, AVAssetReaderOutput)], videoInput: AVAssetWriterInput?, counter: Reencoder.FrameCounter,
                             keepVideo: (@Sendable (Int, Int) -> Bool)?, retimeVideo: (@Sendable (CMSampleBuffer) -> CMSampleBuffer?)? = nil,
                             captureVideo: (@Sendable (Int, CVPixelBuffer) -> Void)? = nil,
                             holdLastVideoFrameUntil: CMTime? = nil, padAudioUntil: CMTime? = nil,
                             trimAudioAt: CMTime? = nil) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for (input, output) in pairs {
                group.enter()
                var sourceIndex = 0, written = 0, outIndex = 0
                var held: CMSampleBuffer?
                var ended = false
                var audioEnd = CMTime.invalid
                var audioFormat: CMFormatDescription?
                let isVideo = input === videoInput
                input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.render.\(input.mediaType.rawValue)")) {
                    while input.isReadyForMoreMediaData {
                        if ended {   // the held last frame was waiting for room
                            if let last = held, let end = holdLastVideoFrameUntil { if input.append(holding(last, until: end)) { counter.increment() } }
                            held = nil; input.markAsFinished(); group.leave(); return
                        }
                        guard let raw = output.copyNextSampleBuffer() else {
                            if isVideo, held != nil, holdLastVideoFrameUntil != nil { ended = true; continue }
                            // Only a resampler's rounding is filled in (a few samples). Sound that genuinely ends before the cut
                            // does (a screen recording, a clip whose audio stops early) is left short, as the source has it.
                            if !isVideo, let end = padAudioUntil, audioEnd.isValid, CMTimeCompare(audioEnd, end) < 0,
                               CMTimeSubtract(end, audioEnd).seconds < Renderer.maxAudioPad, let format = audioFormat,
                               let pad = silence(from: audioEnd, to: end, format: format) {
                                _ = input.append(pad)
                            }
                            input.markAsFinished(); group.leave(); return
                        }
                        guard CMSampleBufferGetNumSamples(raw) > 0 else { continue }
                        var sample = raw
                        if !isVideo {
                            if let end = trimAudioAt {
                                guard let cut = trimmed(sample, at: end) else { continue }     // past the end of the source's sound
                                sample = cut
                            }
                            audioEnd = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sample), CMSampleBufferGetDuration(sample))
                            audioFormat = CMSampleBufferGetFormatDescription(sample)
                        }
                        if isVideo, let keepVideo {
                            defer { sourceIndex += 1 }
                            guard keepVideo(sourceIndex, written) else { continue }
                            written += 1
                        }
                        if isVideo {
                            // the decoded picture of output frame `outIndex`, for a quality check that never re-reads the source
                            if let captureVideo, let pixels = CMSampleBufferGetImageBuffer(raw) { captureVideo(outIndex, pixels) }
                            outIndex += 1
                        }
                        if isVideo, let retimeVideo {
                            guard let stamped = retimeVideo(sample) else { continue }
                            sample = stamped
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

/// The output frame duration a dissolve is measured in for this footage (the same value the export uses).
public func dissolveFrameDuration(for asset: AVAsset) async throws -> CMTime {
    try await ConformTarget.make(asset: asset).frameDuration
}
