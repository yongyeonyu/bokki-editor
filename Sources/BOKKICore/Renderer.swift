import AVFoundation
import BokkiEncoderCore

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

    /// The source's media timescale, made fine enough to hold a chosen frame rate exactly: the least common multiple of the
    /// two (600 and 29.97's 30000 give 30000), so the source's own times still fit. Unchanged without a chosen rate, or
    /// when the multiple would exceed 1/1,000,000 s (BOKKI Encoder `7b1e7b9`).
    static func clock(holding frameRate: Double?, from timescale: Int32) -> Int32 {
        guard let frameRate, timescale > 0 else { return timescale }
        let rate = Int64(frameDuration(fps: frameRate).timescale), own = Int64(timescale)
        func gcd(_ a: Int64, _ b: Int64) -> Int64 { b == 0 ? a : gcd(b, a % b) }
        let lcm = own / gcd(own, rate) * rate
        return lcm <= 1_000_000 ? Int32(lcm) : timescale
    }

    // The default movie clock (600) cannot represent 240 fps. When a render
    // inherits a high rate, give it the same exact clock as an explicit choice.
    static func renderClock(chosen: Double?, nominal: Double, source: Int32) -> Int32 {
        let rate = chosen ?? (nominal >= 100 && nominal <= 240.1 ? nominal : nil)
        return clock(holding: rate, from: source)
    }

    /// 29.97 -> 1001/30000 and so on; anything else to the nearest millisecond-ish rational.
    /// The CLOSEST standard rate wins: 30 and 29.97 are both within 0.2 % of each other, and taking the first match
    /// used to render 30 fps material at 29.97, a drift of a frame every 33 s.
    static func frameDuration(fps: Double) -> CMTime {
        guard fps.isFinite, fps > 1, fps < 1_000_000 else { return CMTime(value: 1, timescale: 30) }
        let exact = EncoderOutputPolicy.frameDuration(framesPerSecond: fps)
        if exact.value == 1001 { return exact }
        let standard = [(1001, 24000), (1001, 30000), (1001, 60000), (1001, 120000), (1, 24), (1, 25), (1, 30), (1, 48), (1, 50), (1, 60), (1, 120), (1, 240)]
        if let (v, t) = standard.min(by: { abs(fps - Double($0.1) / Double($0.0)) < abs(fps - Double($1.1) / Double($1.0)) }),
           abs(fps - Double(t) / Double(v)) < 0.002 * fps {
            return CMTime(value: CMTimeValue(v), timescale: CMTimeScale(t))
        }
        return CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
    }

    /// Where a source's stored pixels must go so that, shown with the first clip's rotation, the picture fits
    /// the first clip's display size (scaled to fit, centred, black bars where the shapes differ).
    func layerTransform(forSource natural: CGSize, transform sourceTransform: CGAffineTransform, clipFill: Bool? = nil, adjust: ClipAdjust? = nil) -> CGAffineTransform {
        JoinLayout.transform(naturalSize: natural, preferredTransform: sourceTransform, targetNaturalSize: storedSize, targetTransform: transform, fill: clipFill ?? (output?.fit == .fill), adjust: adjust)
    }
}

/// How a clip is placed in the frame of the first clip of a join (used by the export and by the editor's preview,
/// so both show the same picture).
public enum JoinLayout {
    /// The layer transform for a clip's stored pixels: shown with the first clip's rotation, scaled to fit its
    /// display size and centred, with black bars where the shapes differ.
    public static func transform(naturalSize natural: CGSize, preferredTransform sourceTransform: CGAffineTransform,
                                 targetNaturalSize storedSize: CGSize, targetTransform transform: CGAffineTransform, fill: Bool = false,
                                 adjust: ClipAdjust? = nil) -> CGAffineTransform {
        // a turned, mirrored or cropped clip is placed as the picture it becomes (ClipAdjust.swift)
        let (sourceTransform, sourceRect) = adjusted(naturalSize: natural, preferredTransform: sourceTransform, adjust: adjust)
        let targetRect = CGRect(origin: .zero, size: storedSize).applying(transform)
        let ratios = (targetRect.width / sourceRect.width, targetRect.height / sourceRect.height)
        let scale = fill ? max(ratios.0, ratios.1) : min(ratios.0, ratios.1)
        let dx = (targetRect.width - sourceRect.width * scale) / 2, dy = (targetRect.height - sourceRect.height * scale) / 2
        return sourceTransform
            .concatenating(CGAffineTransform(translationX: -sourceRect.minX, y: -sourceRect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: dx + targetRect.width * (adjust?.offsetX ?? 0),
                                              y: dy + targetRect.height * (adjust?.offsetY ?? 0)))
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
        captureVideo: (@Sendable (Int, CVPixelBuffer) -> Void)? = nil,
        transformVideo: (@Sendable (CMSampleBuffer) -> CMSampleBuffer?)? = nil,
        pictureRange: CMTimeRange? = nil,
        includeVideo: Bool = true,
        includeAudio: Bool = true
    ) async throws -> Info {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to render.", "렌더링할 영상 트랙이 없습니다."))
        }
        let config = try await VideoEncoderConfig.make(for: conform?.video ?? video, format: conform?.format ?? format, bitrateScale: bitrateScale, output: conform?.output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var sourceAudio = includeAudio ? try await decodableAudioTrack(in: audioTracks) : nil
        // `pictureRange`: a stretch of the cut rendered on its own (a long sped-up cut is rendered in parallel pieces); its
        // frames are stamped on the cut's own output clock, so the pieces are placed one after another by `stitch`.
        let picture = pictureRange ?? segment.range
        let pictureOffset = CMTimeSubtract(picture.start, segment.range.start)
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
        if includeVideo { try cv.insertTimeRange(picture, of: video, at: .zero) }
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
        // where this render's pictures start and end on the cut's output clock (the whole cut unless a piece is rendered)
        var outStart = CMTime.zero, outEnd = segment.duration
        if segment.speed != 1 {
            let whole = CMTimeRange(start: .zero, duration: segment.sourceDuration)
            if conform != nil { cv.scaleTimeRange(whole, toDuration: segment.duration) }
            ca?.scaleTimeRange(whole, toDuration: segment.duration)
            if conform == nil {
                // whole-number arithmetic on the source's own ticks: a frame at source tick t lands at t × (rendered length ÷
                // source length), both lengths in ticks, then expressed on the fine scale — no seconds, no rounding drift
                let out = segment.duration.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                let src = segment.sourceDuration.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                let offset = pictureOffset.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                @Sendable func scaled(_ t: CMTime) -> CMTime {
                    let fine = t.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero)
                    return CMTime(value: fine.value * out.value / max(src.value, 1), timescale: Renderer.retimedTimescale)
                }
                if pictureRange != nil {
                    outStart = Renderer.outputTime(sourceOffset: pictureOffset, segment: segment)
                    outEnd = CMTimeCompare(picture.end, segment.range.end) < 0 ? Renderer.outputTime(sourceOffset: CMTimeSubtract(picture.end, segment.range.start), segment: segment) : segment.duration
                }
                retime = { sample in
                    var timing = CMSampleTimingInfo()
                    CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
                    timing.presentationTimeStamp = scaled(CMTimeAdd(timing.presentationTimeStamp.convertScale(Renderer.retimedTimescale, method: .roundHalfAwayFromZero), offset))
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
            // Place the picture on the reference canvas. The reader can omit repeated frames.
            let natural = try await video.load(.naturalSize), sourceTransform = try await video.load(.preferredTransform)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: cv)
            layer.setTransform(conform.layerTransform(forSource: natural, transform: sourceTransform, clipFill: segment.source.fill, adjust: segment.source.adjust), at: .zero)
            if let crop = JoinLayout.cropRectangle(naturalSize: natural, preferredTransform: sourceTransform, adjust: segment.source.adjust) { layer.setCropRectangle(crop, at: .zero) }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
            instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
            instruction.layerInstructions = [layer]
            let vc = AVMutableVideoComposition()
            vc.renderSize = conform.storedSize
            vc.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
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
        if includeVideo { reader.add(videoOut) }
        var audioOut: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        var audioRate = 0.0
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
            if gain != 1 || segment.hasFade {
                out.audioMix = volumeMix(for: ca, volume: gain, fadeIn: segment.fadeIn, fadeOut: segment.fadeOut, duration: segment.duration, shape: segment.fadeShape)
            }
            reader.add(out)
            audioOut = out
            audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
            audioRate = (write[AVSampleRateKey] as? Double) ?? 0
        }

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // a retimed render's movie length is kept exact (the default 600-tick movie scale would round a piece's length, and
        // the next piece would then start up to a tick early)
        if retime != nil { writer.movieTimeScale = Renderer.retimedTimescale }
        else if let conform, conform.output?.frameRate != nil || conform.frameDuration.seconds <= 0.01 { writer.movieTimeScale = fine }   // the piece's length on the chosen rate's clock
        let videoIn = config.makeInput(timescale: retime != nil ? Renderer.retimedTimescale : fine)
        if includeVideo { writer.add(videoIn) }
        if let audioInput { audioInput.expectsMediaDataInRealTime = false; writer.add(audioInput) }
        guard includeVideo || audioInput != nil else {   // a sound-only pass of a silent cut: nothing to write
            writer.cancelWriting(); try? FileManager.default.removeItem(at: url)
            return Info(frames: 0, hasAudio: false, skippedAudioTracks: max(audioTracks.count - 1, 0))
        }
        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start rendering.", "렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: outStart)

        let counter = Reencoder.FrameCounter()
        let speed = segment.speed
        var pairs: [(AVAssetWriterInput, AVAssetReaderOutput)] = includeVideo ? [(videoIn, videoOut)] : []
        if let audioInput, let audioOut { pairs.append((audioInput, audioOut)) }
        var keep: (@Sendable (Int, Int) -> Bool)?
        if speed > 1, conform == nil {   // a conformed render is already resampled to the target frame rate
            keep = { @Sendable (index: Int, next: Int) -> Bool in
                return index == Renderer.keptIndex(next, speed: speed)
            }
        }
        // The sound must run to the very end of the cut: a resampled (conformed) render can come out a few samples
        // short, and a shortfall under one movie tick (1/600 s) would pull every later cut's sound one tick early.
        await pump(pairs: pairs, videoInput: videoIn, counter: counter, keepVideo: keep, retimeVideo: retime, captureVideo: captureVideo, transformVideo: transformVideo,
                   frameStep: conform?.frameDuration, holdLastVideoFrameUntil: includeVideo ? outEnd : nil, padAudioUntil: soundEnd, trimAudioAt: soundEnd)
        try stopIfCancelled(reader: reader, writer: writer, url: url)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        var sessionEnd = includeVideo ? outEnd : segment.duration   // a frame held to the end of the cut keeps its full length
        // ...and the sound keeps the sample the cut ends in: a cut that ends between two samples (121 frames at 24 fps is
        // 161,333⅓ samples at 32 kHz) ended the sound a third of a sample short, the export stored that cut's sound in whole
        // 1/600 s ticks rounded down, and every later cut's sound came a tick (53 samples) early (C6, 2026-11-28)
        if audioInput != nil, audioRate > 0 {
            let up = CMTimeConvertScale(sessionEnd, timescale: CMTimeScale(audioRate), method: .roundTowardPositiveInfinity)
            if CMTimeCompare(up, sessionEnd) > 0 { sessionEnd = up }
        }
        writer.endSession(atSourceTime: sessionEnd)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Rendering failed.", "렌더링에 실패했습니다.")) }
        guard !includeVideo || counter.count > 0 else { throw CoreError(tr("Rendering produced no frames.", "렌더링 결과에 프레임이 없습니다.")) }
        if includeVideo, let conform, CMTimeMultiply(conform.frameDuration, multiplier: Int32(clamping: counter.count)) < outEnd {
            throw CoreError(tr("The converted clip ended before its last frame.", "변환한 영상이 마지막 프레임 전에 끝났어요."))
        }
        return Info(frames: counter.count, hasAudio: audioInput != nil, skippedAudioTracks: max(audioTracks.count - 1, 0))
    }

    /// How many pieces a long sped-up cut is rendered in at once (its pictures only; the sound is one pass). On the Mac a
    /// second decoder session nearly doubles the throughput (7 s alone, 8 s for two at once), but on an iPhone 18 Pro Max it
    /// gained nothing (58 s either way), so one piece is the default; BOKKI_PIECES=2 turns the parallel render on.
    static var parallelPieces: Int { Int(ProcessInfo.processInfo.environment["BOKKI_PIECES"] ?? "") ?? 1 }
    /// A sped-up cut with at least this many source frames is rendered in pieces.
    static let parallelMinimumFrames = 1200

    /// True when `segment` is rendered in parallel pieces: a whole-number speed of 2 or more (so each piece keeps the same
    /// frames the whole would — every speed-th one from a piece start that is itself a kept frame), not conformed, long.
    static func rendersInPieces(_ segment: CutSegment, conform: ConformTarget?, sourceFrames: Int) -> Bool {
        conform == nil && segment.speed >= 2 && segment.speed == segment.speed.rounded() && sourceFrames >= parallelMinimumFrames && parallelPieces > 1
    }

    /// A long sped-up cut rendered in pieces: the picture files in order with the output length each covers, the sound
    /// file (nil for a silent cut), and the whole's frame count. The exporter places the pieces one after another.
    struct Pieces {
        var video: [(url: URL, duration: CMTime)]
        var audio: URL?
        var info: Info
    }

    /// `renderSegment` for a long sped-up cut: the pictures in `pieces` stretches rendered at once (each starting on a kept
    /// frame, so the kept frames and their output times are exactly the whole's) and the sound in one pass. The files are
    /// the caller's to place and to delete. `captureVideo` is called with the output frame index of the whole cut.
    static func renderSegmentInPieces(
        asset: AVAsset, segment: CutSegment, grid: FrameGrid, bitrateScale: Double,
        captureVideo: (@Sendable (Int, CVPixelBuffer) -> Void)? = nil
    ) async throws -> Pieces {
        let frames = grid.frameTimes(in: segment.range)
        let step = Int(segment.speed)
        let keptTotal = keptCount(frames.count, speed: segment.speed)
        // two pieces: a third would bring little (decoding scales to about two sessions) and each join rounds the piece's
        // length to the movie's 600-tick scale, under a millisecond that the verifier's 2 ms tolerance must absorb
        let pieces = max(2, min(parallelPieces, 2, keptTotal / 60))
        // piece k starts at kept frame n_k (source frame n_k × step): the kept frames split evenly
        var starts: [Int] = [0]
        for k in 1..<pieces { starts.append((keptTotal * k / pieces) * step) }
        var ranges: [(outIndex: Int, range: CMTimeRange)] = []
        for (k, s) in starts.enumerated() {
            let end = k + 1 < starts.count ? frames[frames.startIndex + starts[k + 1]] : segment.range.end
            ranges.append((s / step, CMTimeRange(start: frames[frames.startIndex + s], end: end)))
        }
        let folder = FileManager.default.temporaryDirectory
        let audioURL = folder.appendingPathComponent("bokki-piece-audio-\(UUID().uuidString).mov")
        let pieceURLs = ranges.map { _ in folder.appendingPathComponent("bokki-piece-\(UUID().uuidString).mov") }
        // the output length each piece covers: from its start to the next piece's start on the cut's clock
        let placements = ranges.map { outputTime(sourceOffset: CMTimeSubtract($0.range.start, segment.range.start), segment: segment) } + [segment.duration]
        let lengths = (0..<ranges.count).map { CMTimeSubtract(placements[$0 + 1], placements[$0]) }
        debugLog("render in \(ranges.count) pieces: \(ranges.map { String(format: "%.2f-%.2f", $0.range.start.seconds, $0.range.end.seconds) })")

        var infos = [Info?](repeating: nil, count: ranges.count)
        var audioInfo: Info?
        do {
        try await withThrowingTaskGroup(of: (Int, Info).self) { group in
            // the sound, in one pass (it is cheap: no pictures are decoded)
            group.addTask { (-1, try await renderSegment(asset: asset, segment: segment, to: audioURL, bitrateScale: bitrateScale, includeVideo: false)) }
            for (k, piece) in ranges.enumerated() {
                let base = piece.outIndex
                let capture: (@Sendable (Int, CVPixelBuffer) -> Void)? = captureVideo.map { c in { index, pixels in c(base + index, pixels) } }
                group.addTask { (k, try await renderSegment(asset: asset, segment: segment, to: pieceURLs[k], bitrateScale: bitrateScale, captureVideo: capture, pictureRange: piece.range, includeAudio: false)) }
            }
            for try await (k, info) in group {
                debugLog("piece \(k) done: \(info.frames) frames")
                if k < 0 { audioInfo = info } else { infos[k] = info }
            }
        }
        } catch {
            // one piece failed (or the export was cancelled): the others' files are not the caller's to find
            for f in pieceURLs + [audioURL] { try? FileManager.default.removeItem(at: f) }
            throw error
        }
        let pieceInfos = infos.compactMap { $0 }
        guard pieceInfos.count == ranges.count else {
            for f in pieceURLs + [audioURL] { try? FileManager.default.removeItem(at: f) }
            throw CoreError(tr("Rendering failed.", "렌더링에 실패했습니다."))
        }
        let hasAudio = audioInfo?.hasAudio == true
        if !hasAudio { try? FileManager.default.removeItem(at: audioURL) }
        return Pieces(video: Array(zip(pieceURLs, lengths)).map { (url: $0.0, duration: $0.1) }, audio: hasAudio ? audioURL : nil,
                      info: Info(frames: pieceInfos.reduce(0) { $0 + $1.frames }, hasAudio: hasAudio, skippedAudioTracks: audioInfo?.skippedAudioTracks ?? 0))
    }


    /// Only the sound of `range`, at `volume`, as an AAC movie that starts at time zero (the picture is copied elsewhere).
    public static func renderAudio(asset: AVAsset, range: CMTimeRange, volume: Double, fadeIn: Double = 0, fadeOut: Double = 0, shape: [FadePoint]? = nil, to url: URL) async throws {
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
        if volume != 1 || fadeIn > 0 || fadeOut > 0 || shape != nil { out.audioMix = volumeMix(for: ca, volume: volume, fadeIn: fadeIn, fadeOut: fadeOut, duration: range.duration, shape: shape) }
        reader.add(out)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? CoreError(tr("Couldn't start the audio render.", "오디오 렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        await pump(pairs: [(input, out)], videoInput: nil, counter: Reencoder.FrameCounter(), keepVideo: nil, padAudioUntil: soundEnd, trimAudioAt: soundEnd)
        try stopIfCancelled(reader: reader, writer: writer, url: url)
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
            AVEncoderBitRateKey: encodableAACBitrate(min(max(sourceBitrate, 128_000 * channels / 2), 160_000 * channels), sampleRate: rate, channels: channels),
        ]
        return (pcm, aac)
    }

    /// `requested`, moved into the bitrates the AAC encoder accepts at this sample rate and channel count: the highest one
    /// not above it, else the lowest. 64 kb/s a channel is too much below about 22 kHz (8 kHz mono takes at most 24 kb/s)
    /// and the writer fails with "Cannot Encode Media" (BOKKI Encoder `567f473`, `EncoderPortTests`).
    static func encodableAACBitrate(_ requested: Int, sampleRate: Double, channels: Int) -> Int {
        guard let input = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: AVAudioChannelCount(max(channels, 1)), interleaved: true),
              let output = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: max(channels, 1)]),
              let rates = AVAudioConverter(from: input, to: output)?.applicableEncodeBitRates?.map(\.intValue), let lowest = rates.min()
        else { return requested }
        return rates.filter { $0 <= requested }.max() ?? lowest
    }

    /// The gain of a track, with a fade in at the start and a fade out at the end (seconds on the rendered timeline), or a
    /// piece's share of a cut's fades (`shape`, see `CutSegment.fadeShape`).
    static func volumeMix(for track: AVAssetTrack, volume: Double, fadeIn: Double = 0, fadeOut: Double = 0, duration: CMTime = .invalid, shape: [FadePoint]? = nil) -> AVAudioMix {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        if duration.isValid, duration.seconds > 0 {
            let points = shape ?? FadeEnvelope.points(fadeIn: fadeIn, fadeOut: fadeOut, duration: duration.seconds)   // the two fades never overlap
            FadeEnvelope.apply(points, volume: Float(volume), to: parameters, at: .zero, length: duration.seconds)
        } else {
            parameters.setVolume(Float(volume), at: .zero)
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
        // rounded up: a cut that ends between two samples (121 frames at 24 fps is 161,333⅓ samples at 32 kHz) keeps the
        // sample it ends in. Rounded to the nearest, the sound ended a third of a sample short of the cut; the export stores
        // that gap in whole 1/600 s ticks, dropped it, and every later cut's sound came a tick (53 samples) early.
        let keep = Int((CMTimeSubtract(end, start).seconds * asbd.mSampleRate - 1e-6).rounded(.up))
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

    /// Where a point `sourceOffset` into a sped-up cut's source lands on the cut's output clock: whole-number arithmetic on
    /// ticks, offset × (rendered length ÷ source length), both lengths on the fine scale.
    static func outputTime(sourceOffset: CMTime, segment: CutSegment) -> CMTime {
        let out = segment.duration.convertScale(retimedTimescale, method: .roundHalfAwayFromZero)
        let src = segment.sourceDuration.convertScale(retimedTimescale, method: .roundHalfAwayFromZero)
        let fine = sourceOffset.convertScale(retimedTimescale, method: .roundHalfAwayFromZero)
        return CMTime(value: fine.value * out.value / max(src.value, 1), timescale: retimedTimescale)
    }

    /// AVAssetReaderVideoCompositionOutput can skip unchanged ticks (every second tick
    /// for 29.97 → 59.94). Hold the last composed picture up to the next one's PTS.
    /// Pull one frame at a time so writer back pressure also applies to repeats.
    /// Each instance is accessed only from the video input's serial pump queue.
    private final class ConformedFrames: @unchecked Sendable {
        let step: CMTime
        let end: CMTime
        private var time = CMTime.zero
        private var current: CMSampleBuffer?
        private var upcoming: CMSampleBuffer?

        init(step: CMTime, end: CMTime) {
            self.step = step
            self.end = end
        }

        func next(from output: AVAssetReaderOutput) -> CMSampleBuffer? {
            guard time < end else { return nil }
            if current == nil {
                guard let first = output.copyNextSampleBuffer() else { return nil }
                current = first
                upcoming = output.copyNextSampleBuffer()
            }
            while let next = upcoming, next.presentationTimeStamp <= time {
                current = next
                upcoming = output.copyNextSampleBuffer()
            }
            guard let current else { return nil }
            let duration = CMTimeMinimum(step, CMTimeSubtract(end, time))
            let pts = time
            time = CMTimeAdd(time, step)
            if current.presentationTimeStamp == pts, current.duration == duration { return current }
            var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var frame: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: current, sampleTimingEntryCount: 1,
                                                 sampleTimingArray: &timing, sampleBufferOut: &frame)
            return frame
        }
    }

    static func pump(pairs: [(AVAssetWriterInput, AVAssetReaderOutput)], videoInput: AVAssetWriterInput?, counter: Reencoder.FrameCounter,
                             keepVideo: (@Sendable (Int, Int) -> Bool)?, retimeVideo: (@Sendable (CMSampleBuffer) -> CMSampleBuffer?)? = nil,
                             captureVideo: (@Sendable (Int, CVPixelBuffer) -> Void)? = nil,
                             transformVideo: (@Sendable (CMSampleBuffer) -> CMSampleBuffer?)? = nil,
                             frameStep: CMTime? = nil, holdLastVideoFrameUntil: CMTime? = nil, padAudioUntil: CMTime? = nil,
                             trimAudioAt: CMTime? = nil) async {
        await PumpLanes.run(count: pairs.count) { lanes in
            for (lane, (input, output)) in pairs.enumerated() {
                var sourceIndex = 0, written = 0, outIndex = 0
                var held: CMSampleBuffer?
                var ended = false
                var audioEnd = CMTime.invalid
                var audioFormat: CMFormatDescription?
                let isVideo = input === videoInput
                let frames: ConformedFrames?
                if isVideo, let frameStep, let end = holdLastVideoFrameUntil {
                    frames = ConformedFrames(step: frameStep, end: end)
                } else { frames = nil }
                // A failed append means the writer has failed: it never asks for more data again, so this input is
                // finished here, or the pump would wait forever. The caller reads the writer's error.
                // A failed append ends every input of the pump, not just its own: once the writer has failed it never asks
                // the other input for data again either, and that input waited forever (a look clip that was neither
                // made nor failed, the simulator, 2026-11-30).
                func finish() { if lanes.end(lane) { input.markAsFinished() } }
                func fail() { lanes.endAll(); finish() }
                input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.render.\(input.mediaType.rawValue)")) {
                    // an input ended by another one's failure while it is in here leaves the group only on its way out,
                    // so nothing appends to the writer after the pump has returned
                    guard lanes.enter(lane) else { return }
                    defer { lanes.exit(lane) }
                    while !lanes.isEnded(lane), input.isReadyForMoreMediaData {
                        if ended {   // the held last frame was waiting for room
                            if let last = held, let end = holdLastVideoFrameUntil { if input.append(holding(last, until: end)) { counter.increment() } }
                            held = nil; finish(); return
                        }
                        let next = frames == nil ? output.copyNextSampleBuffer() : frames?.next(from: output)
                        guard let raw = next else {
                            if isVideo, held != nil, holdLastVideoFrameUntil != nil { ended = true; continue }
                            // Only a resampler's rounding is filled in (a few samples). Sound that genuinely ends before the cut
                            // does (a screen recording, a clip whose audio stops early) is left short, as the source has it.
                            if !isVideo, let end = padAudioUntil, audioEnd.isValid, CMTimeCompare(audioEnd, end) < 0,
                               CMTimeSubtract(end, audioEnd).seconds < Renderer.maxAudioPad, let format = audioFormat,
                               let pad = silence(from: audioEnd, to: end, format: format) {
                                _ = input.append(pad)
                            }
                            finish(); return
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
                            // the picture is redrawn before it is encoded (a colour look); a frame that cannot be drawn stays as it was
                            if let transformVideo, let changed = transformVideo(sample) { sample = changed }
                        }
                        if isVideo, let retimeVideo {
                            guard let stamped = retimeVideo(sample) else { continue }
                            sample = stamped
                        }
                        if isVideo, frames == nil, holdLastVideoFrameUntil != nil {
                            if let previous = held {
                                guard input.append(previous) else { fail(); return }
                                counter.increment()
                            }
                            held = sample
                        } else {
                            guard input.append(sample) else { fail(); return }
                            if isVideo { counter.increment() }
                        }
                    }
                }
            }
        }
    }

    /// After a pump: when the task was cancelled, stops the reader and the writer, deletes the half-written `url` and throws.
    static func stopIfCancelled(reader: AVAssetReader?, writer: AVAssetWriter, url: URL) throws {
        guard Task.isCancelled else { return }
        reader?.cancelReading()
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: url)
        throw CancellationError()
    }
}

/// Which inputs of one pump have ended. Each leaves the pump's group exactly once, whichever queue ends it, and never
/// while its own block is running: an input ended from another queue leaves when its block returns.
package final class PumpLanes: @unchecked Sendable {
    private let lock = NSLock()
    private let count: Int
    private var ended: [Bool]
    private var inside: [Bool]
    private var left: [Bool]
    private let group: DispatchGroup
    /// Reserve every lane before registering the first writer callback. A failure
    /// can arrive immediately, and cancellation may precede all callbacks.
    package static func run(count: Int, register: (PumpLanes) -> Void) async {
        let group = DispatchGroup()
        let lanes = PumpLanes(count: count, group: group)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                if !Task.isCancelled { register(lanes) }
                group.notify(queue: .global()) { done.resume() }
            }
        } onCancel: {
            // A blocked writer may never request more samples. Only callbacks
            // already inside the writer need to drain before stopIfCancelled.
            lanes.endAll()
        }
    }

    package enum Step { case more, finished, failed }

    package func feed(_ lane: Int, input: AVAssetWriterInput, queue: String, step: @escaping () -> Step) {
        guard !isEnded(lane) else { return }
        input.requestMediaDataWhenReady(on: DispatchQueue(label: queue)) { [self] in
            guard enter(lane) else { return }
            defer { exit(lane) }
            while !isEnded(lane), input.isReadyForMoreMediaData {
                switch step() {
                case .more: continue
                case .finished:
                    if end(lane) { input.markAsFinished() }
                    return
                case .failed:
                    endAll()
                    return
                }
            }
        }
    }

    init(count: Int, group: DispatchGroup) {
        for _ in 0..<count { group.enter() }
        self.count = count
        ended = Array(repeating: false, count: count); inside = ended; left = ended
        self.group = group
    }
    /// The input's block starts; false when the input has ended (the block returns at once).
    func enter(_ lane: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !ended[lane], !inside[lane] else { return false }
        inside[lane] = true
        return true
    }
    /// The input's block returns: an ended input leaves the group now.
    func exit(_ lane: Int) {
        lock.lock(); inside[lane] = false; let leave = leaveIfDone(lane); lock.unlock()
        if leave { group.leave() }
    }
    /// Ends one input; true when this call ended it (the caller then marks it finished).
    func end(_ lane: Int) -> Bool {
        lock.lock(); let first = !ended[lane]; ended[lane] = true; let leave = leaveIfDone(lane); lock.unlock()
        if leave { group.leave() }
        return first
    }
    /// Ends every input that is still open, without marking them finished (the writer has failed; the caller reads its error).
    func endAll() { for lane in 0..<count { _ = end(lane) } }
    func isEnded(_ lane: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return ended[lane] }
    /// Under the lock: whether `lane` leaves the group now (ended, out of its block, not left yet).
    private func leaveIfDone(_ lane: Int) -> Bool {
        guard ended[lane], !inside[lane], !left[lane] else { return false }
        left[lane] = true
        return true
    }
}

/// The output frame duration a dissolve is measured in for this footage (the same value the export uses).
public func dissolveFrameDuration(for asset: AVAsset) async throws -> CMTime {
    try await ConformTarget.make(asset: asset).frameDuration
}
