import AVFoundation

/// A plan whose cross-dissolves have been rendered into short intermediate clips, ready to export like any other plan.
/// Keep it alive until the export and its verification are done, then call `cleanup()`.
public struct PreparedPlan: Sendable {
    /// The segments to export and verify: the dissolve parts are ordinary segments of the intermediate clips.
    public let plan: EditPlan
    /// Things the user should hear about (a dissolve that was skipped, how much was re-encoded for dissolves).
    public let notes: [String]
    /// Seconds of the output that are dissolve (re-encoded); everything else around them is still a copy.
    public let dissolveSeconds: Double
    let files: [URL]

    public func cleanup() {
        guard ProcessInfo.processInfo.environment["BOKKI_KEEP_TEMP"] == nil else { return }   // debugging: keep the rendered dissolves
        for url in files { try? FileManager.default.removeItem(at: url) }
    }
}

/// Cross-dissolves between segments. Only the dissolve itself is re-encoded: the end of one segment and the start of
/// the next are blended into a short clip (in the format of the join's reference clip), and the segments around it are
/// shortened by what the clip replaces. They stay stream copies, exactly as without a dissolve.
///
///     before:   [ A .............. ][ B .............. ]
///     after:    [ A' ......... ][ D ][ B' ........... ]      D = A's last L + B's first L, blended; the output is L shorter
public enum DissolvePlan {
    /// Renders the dissolves of `plan`. A plan without dissolves comes back unchanged.
    public static func prepare(_ wanted: EditPlan, output: OutputSpec? = nil, burnSubtitles: Bool = false, provider: SourceAssetProvider = FileSourceProvider()) async throws -> PreparedPlan {
        // timelapse cuts first: each becomes its made clip (kept in the timelapse cache, not removed by `cleanup`)
        // timelapses first, then looks: a timelapse with a look is graded as the made timelapse
        let plan = try await LookBaker.substitute(try await TimelapseBaker.substitute(wanted, provider: provider), provider: provider)
        guard plan.segments.contains(where: { $0.transitionOut != nil || $0.filler }) || !plan.overlays.isEmpty || (burnSubtitles && !plan.subtitles.isEmpty) else {
            return PreparedPlan(plan: plan, notes: [], dissolveSeconds: 0, files: [])
        }
        let assets = SourceAssets(provider: provider)
        let grids = try await CutExporter.loadGrids(plan, assets: assets)
        // the dissolve is rendered in the format the whole join is exported in, so it is copied like the rest
        guard let join = try await Compatibility.analyse(plan.originalSources, weights: plan.sourceWeights, provider: provider) else {
            return PreparedPlan(plan: plan, notes: [], dissolveSeconds: 0, files: [])
        }
        let target = try await ConformTarget.make(asset: try await assets.asset(for: join.reference), output: output)
        let frame = target.frameDuration
        // dissolves, gaps and overlays are all encoded in the target's format: refuse now if this device has no encoder for it
        _ = try await VideoEncoderConfig.make(for: target.video, format: target.format, bitrateScale: Reencoder.bitrateLadder[0], output: target.output)

        var result: [CutSegment] = []
        var files: [URL] = []
        // a render that throws (or a cancelled export) leaves no dissolve, gap or overlay files behind
        var prepared = false
        defer { if !prepared { for url in files { try? FileManager.default.removeItem(at: url) } } }
        var notes: [String] = []
        var rendered = 0.0
        var skipped = 0
        var current = plan.segments[0]
        // where `current` starts inside its cut (output seconds): a dissolve before it took the cut's first part
        var currentOffset = 0.0
        for i in plan.segments.indices {
            try Task.checkCancellation()
            var a = current
            let wanted = a.transitionOut
            a.transitionOut = nil
            guard i + 1 < plan.segments.count, let wanted else {
                result.append(a)
                if i + 1 < plan.segments.count { current = plan.segments[i + 1]; currentOffset = 0 }
                continue
            }
            let b = plan.segments[i + 1]
            // the cuts' whole fades: a fade that reaches into the dissolve goes on inside it (see `FadeEnvelope`)
            let fadesA = FadeEnvelope.points(of: plan.segments[i]), fadesB = FadeEnvelope.points(of: b)
            let offsetA = currentOffset

            func skip() { skipped += 1; result.append(a); current = b; currentOffset = 0 }
            guard let ga = grids[a.source], let gb = grids[b.source] else { skip(); continue }

            // at most half of either side, a whole number of output frames, and at least two
            // output lengths: a sped-up side has its dissolve window as many output frames, which is more source footage
            let half = min(a.duration.seconds, b.duration.seconds) / 2
            // rounded to the nearest frame: 0.5 s at 29.97 fps is 15 frames (not 14, which is 33 ms short of what the timeline shows)
            var n = Int((min(wanted, half) / frame.seconds).rounded())
            guard n >= 2 else { skip(); continue }
            // n output frames of a sped-up side are n * speed frames of its source
            let tailSpan = CMTimeMultiplyByFloat64(CMTimeMultiply(frame, multiplier: Int32(n)), multiplier: a.speed)
            let headSpan = CMTimeMultiplyByFloat64(CMTimeMultiply(frame, multiplier: Int32(n)), multiplier: b.speed)
            var tailStart = ga.nearest(CMTimeSubtract(a.end.cmTime, tailSpan))
            var headEnd = gb.nearest(CMTimeAdd(b.start.cmTime, headSpan))
            guard CMTimeCompare(tailStart, a.start.cmTime) > 0, CMTimeCompare(headEnd, b.end.cmTime) < 0 else { skip(); continue }
            // both sides must really have n frames' worth of footage after snapping to their own frame grids
            let tail = CMTimeSubtract(a.end.cmTime, tailStart).seconds / a.speed, head = CMTimeSubtract(headEnd, b.start.cmTime).seconds / b.speed
            debugLog("dissolve: wanted \(wanted) frame \(frame.seconds) n \(n) a.end \(a.end.seconds) tailStart \(tailStart.seconds) tail \(tail) b.start \(b.start.seconds) headEnd \(headEnd.seconds) head \(head)")
            n = min(n, Int((tail / frame.seconds + 0.5).rounded(.down)), Int((head / frame.seconds + 0.5).rounded(.down)))
            debugLog("dissolve: n after snapping \(n)")
            guard n >= 2 else { skip(); continue }
            // the window of the final n: a shorter dissolve takes its frames from the ends, so both ends are placed again
            tailStart = ga.nearest(CMTimeSubtract(a.end.cmTime, CMTimeMultiplyByFloat64(CMTimeMultiply(frame, multiplier: Int32(n)), multiplier: a.speed)))
            headEnd = gb.nearest(CMTimeAdd(b.start.cmTime, CMTimeMultiplyByFloat64(CMTimeMultiply(frame, multiplier: Int32(n)), multiplier: b.speed)))
            guard CMTimeCompare(tailStart, a.start.cmTime) > 0, CMTimeCompare(headEnd, b.end.cmTime) < 0 else { skip(); continue }

            // where the dissolve's window sits in each cut, in output seconds: A's tail starts this far into `a`, B's head is this long
            let tailOffset = CMTimeSubtract(tailStart, a.start.cmTime).seconds / a.speed
            let headLength = CMTimeSubtract(headEnd, b.start.cmTime).seconds / b.speed

            let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-dissolve-\(UUID().uuidString).mov")
            files.append(url)
            // a sped-up side first becomes its own clip of exactly the window (retimed like the export), so the blend reads plain frames
            var sideA: (asset: AVAsset, start: CMTime) = (try await assets.asset(for: a.source), tailStart)
            var sideB: (asset: AVAsset, start: CMTime) = (try await assets.asset(for: b.source), b.start.cmTime)
            if a.speed != 1 {
                let window = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-dissolve-tail-\(UUID().uuidString).mov")
                files.append(window)
                let segment = CutSegment(source: a.source, start: RationalTime(tailStart), end: a.end, speed: a.speed)
                let made = try await Renderer.renderSegment(asset: sideA.asset, segment: segment, to: window, bitrateScale: Reencoder.bitrateLadder[0])
                guard made.frames >= n else { throw CoreError(tr("A dissolve's tail came out with \(made.frames) frames instead of \(n).", "디졸브 앞부분이 \(n)프레임이 아니라 \(made.frames)프레임으로 만들어졌습니다.")) }
                sideA = (AVURLAsset(url: window), .zero)
            }
            if b.speed != 1 {
                let window = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-dissolve-head-\(UUID().uuidString).mov")
                files.append(window)
                let segment = CutSegment(source: b.source, start: b.start, end: RationalTime(headEnd), speed: b.speed)
                let made = try await Renderer.renderSegment(asset: sideB.asset, segment: segment, to: window, bitrateScale: Reencoder.bitrateLadder[0])
                guard made.frames >= n else { throw CoreError(tr("A dissolve's head came out with \(made.frames) frames instead of \(n).", "디졸브 뒷부분이 \(n)프레임이 아니라 \(made.frames)프레임으로 만들어졌습니다.")) }
                sideB = (AVURLAsset(url: window), .zero)
            }
            let info = try await Renderer.renderDissolve(
                a: sideA.asset, aStart: sideA.start,
                b: sideB.asset, bStart: sideB.start,
                fillA: a.source.fill, fillB: b.source.fill, adjustA: a.source.adjust, adjustB: b.source.adjust,
                volumeA: a.volume, volumeB: b.volume,
                fadesA: plan.segments[i].hasFade ? FadeEnvelope.slice(fadesA, from: offsetA + tailOffset, to: offsetA + a.duration.seconds) : nil,
                fadesB: b.hasFade ? FadeEnvelope.slice(fadesB, from: 0, to: headLength) : nil,
                style: a.transitionStyle ?? .dissolve, frames: n, target: target, to: url, bitrateScale: Reencoder.bitrateLadder[0])
            guard info.frames == n else {
                throw CoreError(tr("A dissolve came out with \(info.frames) frames instead of \(n).", "디졸브가 \(n)프레임이 아니라 \(info.frames)프레임으로 만들어졌습니다."))
            }
            let clipGrid = try await FrameGrid.load(AVURLAsset(url: url), name: url.lastPathComponent)
            let dissolve = CutSegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(clipGrid.end), prerendered: true)
            rendered += clipGrid.end.seconds

            a.end = RationalTime(tailStart)
            // each shortened side plays its share of its cut's fades: a fade out runs on into the dissolve, a fade in began in it
            if plan.segments[i].hasFade { a = FadeEnvelope.piece(a, of: fadesA, from: offsetA, to: offsetA + tailOffset) }
            result.append(a)
            result.append(dissolve)
            var rest = b
            rest.start = RationalTime(headEnd)
            if b.hasFade { rest = FadeEnvelope.piece(rest, of: fadesB, from: headLength, to: b.duration.seconds) }
            current = rest
            currentOffset = headLength
        }
        // gaps: black picture and silence, rendered once in the join's format like a dissolve
        var gapSeconds = 0.0
        if result.contains(where: { $0.filler }) {
            let reference = try await assets.asset(for: join.reference)
            for i in result.indices where result[i].filler {
                // a whole number of output frames, the nearest to the length the timeline has (as for a dissolve)
                let length = result[i].duration
                let frames = max(Int((length.seconds / frame.seconds).rounded()), 1)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-gap-\(UUID().uuidString).mov")
                files.append(url)
                let info = try await Renderer.renderFiller(reference: reference, frames: frames, target: target, to: url, bitrateScale: Reencoder.bitrateLadder[0])
                guard info.frames == frames else {
                    throw CoreError(tr("An empty stretch came out with \(info.frames) frames instead of \(frames).", "빈 구간이 \(frames)프레임이 아니라 \(info.frames)프레임으로 만들어졌습니다."))
                }
                let clipGrid = try await FrameGrid.load(AVURLAsset(url: url), name: url.lastPathComponent)
                result[i] = CutSegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(clipGrid.end), prerendered: true)
                gapSeconds += clipGrid.end.seconds
            }
            notes.append(String(format: tr("Empty stretches: %.2f s rendered as black and silence.", "빈 구간: %.2f초를 검은 화면과 무음으로 만들었습니다."), gapSeconds))
        }
        // overlays: the base under each one is re-encoded together with it; the rest stays as it is
        var overlaySeconds = 0.0
        var layers = plan.overlays
        if burnSubtitles, !plan.subtitles.isEmpty {
            // the canvas as the viewer sees it (the first video's size with its rotation, or the chosen canvas)
            let canvas = CGRect(origin: .zero, size: target.storedSize).applying(target.transform).size
            CutExporter.perf("prepare: burning \(plan.subtitles.count) subtitle(s) on a \(Int(abs(canvas.width)))x\(Int(abs(canvas.height))) canvas")
            layers += try await SubtitleBurn.overlays(for: plan.subtitles, style: plan.subtitleStyle, canvas: CGSize(width: abs(canvas.width), height: abs(canvas.height)), files: &files)
            CutExporter.perf("prepare: subtitle stills written")
        }
        if !layers.isEmpty {
            CutExporter.perf("prepare: applying \(layers.count) overlay(s)")
            let applied = try await OverlayPlan.apply(to: result, overlays: layers, target: target, assets: assets)
            result = applied.segments
            files += applied.files
            overlaySeconds = applied.seconds
            if overlaySeconds > 0 {
                notes.append(String(format: tr("Overlays and subtitles: %.2f s re-encoded; the rest of the picture is still copied.", "오버레이·자막: %.2f초만 재인코딩했고, 나머지 영상은 그대로 복사합니다."), overlaySeconds))
            }
        }
        if skipped > 0 {
            notes.append(tr("\(skipped) dissolve(s) were skipped because the neighbouring cuts are too short or have a changed speed.", "이웃한 컷이 너무 짧거나 속도가 달라 디졸브 \(skipped)개를 건너뛰었습니다."))
        }
        if rendered > 0 {
            notes.append(String(format: tr("Dissolves: %.2f s re-encoded; the cuts around them are still exact copies.", "디졸브: %.2f초만 재인코딩했고, 주변 컷은 그대로 복사합니다."), rendered))
        }
        prepared = true
        return PreparedPlan(plan: EditPlan(segments: result, overlays: [], audio: plan.audio, subtitles: plan.subtitles, subtitleStyle: plan.subtitleStyle), notes: notes, dissolveSeconds: rendered + gapSeconds + overlaySeconds, files: files)
    }
}

extension Renderer {
    /// `frames` output frames (at the target's frame rate) that cross-dissolve from the footage of `a` starting at
    /// `aStart` into the footage of `b` starting at `bStart`, with the sound cross-faded. One movie starting at time zero,
    /// in the target's codec, colour, size and sound format.
    static func renderDissolve(
        a: AVAsset, aStart: CMTime, b: AVAsset, bStart: CMTime, fillA: Bool? = nil, fillB: Bool? = nil, adjustA: ClipAdjust? = nil, adjustB: ClipAdjust? = nil, volumeA: Double = 1, volumeB: Double = 1,
        fadesA: [FadePoint]? = nil, fadesB: [FadePoint]? = nil, style: TransitionStyle = .dissolve,
        frames: Int, target: ConformTarget, to url: URL, bitrateScale: Double
    ) async throws -> Info {
        guard let videoA = try await a.loadTracks(withMediaType: .video).first, let videoB = try await b.loadTracks(withMediaType: .video).first else {
            throw CoreError(tr("No video track to render.", "렌더링할 영상 트랙이 없습니다."))
        }
        let length = CMTimeMultiply(target.frameDuration, multiplier: Int32(frames))
        let config = try await VideoEncoderConfig.make(for: target.video, format: target.format, bitrateScale: bitrateScale, output: target.output, sourceFrameCount: frames)

        let composition = AVMutableComposition()
        guard let cvA = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let cvB = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the render.", "렌더링을 준비하지 못했습니다."))
        }
        // never ask a source for footage it does not have
        let aLength = CMTimeMinimum(length, CMTimeSubtract(try await videoA.load(.timeRange).end, aStart))
        let bLength = CMTimeMinimum(length, CMTimeSubtract(try await videoB.load(.timeRange).end, bStart))
        try cvA.insertTimeRange(CMTimeRange(start: aStart, duration: aLength), of: videoA, at: .zero)
        try cvB.insertTimeRange(CMTimeRange(start: bStart, duration: bLength), of: videoB, at: .zero)

        // sound: whichever side has some is cross-faded (A fades out, B fades in)
        // each side keeps its cut's volume (a muted cut stays silent through the dissolve; its
        // voice is kept at zero so the piece still has a sound track like the cuts around it)
        // and each side's own fades over the window (a cut's fade out that runs into the dissolve, a fade in that starts in it)
        var voices: [(track: AVMutableCompositionTrack, source: AVAssetTrack, fadesOut: Bool, volume: Float, fades: [FadePoint]?)] = []
        for (asset, start, span, fadesOut, volume, fades) in [(a, aStart, aLength, true, volumeA, fadesA), (b, bStart, bLength, false, volumeB, fadesB)] {
            guard let source = try await decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) else { continue }
            let wanted = CMTimeRange(start: start, duration: span)
            if let sound = try await FrameGrid.soundRange(of: asset) {
                let overlap = wanted.intersection(sound)
                if overlap.isEmpty || overlap.duration.seconds < 0.001 { continue }
            }
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try track.insertTimeRange(wanted, of: source, at: .zero)
            voices.append((track, source, fadesOut, Float(volume), fades))
        }
        // exactly `frames` frames: anything the sources add beyond that is cut off
        if CMTimeCompare(composition.duration, length) > 0 {
            composition.removeTimeRange(CMTimeRange(start: length, end: composition.duration))
        }
        let total = composition.duration
        guard CMTimeCompare(total, .zero) > 0 else { throw CoreError(tr("Nothing to dissolve.", "디졸브할 장면이 없습니다.")) }

        let naturalA = try await videoA.load(.naturalSize), transformA = try await videoA.load(.preferredTransform)
        let naturalB = try await videoB.load(.naturalSize), transformB = try await videoB.load(.preferredTransform)
        let layerA = AVMutableVideoCompositionLayerInstruction(assetTrack: cvA)
        let placeA = target.layerTransform(forSource: naturalA, transform: transformA, clipFill: fillA, adjust: adjustA)
        let cropA = JoinLayout.cropRectangle(naturalSize: naturalA, preferredTransform: transformA, adjust: adjustA)
        layerA.setTransform(placeA, at: .zero)
        if let cropA { layerA.setCropRectangle(cropA, at: .zero) }
        let layerB = AVMutableVideoCompositionLayerInstruction(assetTrack: cvB)
        let placeB = target.layerTransform(forSource: naturalB, transform: transformB, clipFill: fillB, adjust: adjustB)
        layerB.setTransform(placeB, at: .zero)
        if let crop = JoinLayout.cropRectangle(naturalSize: naturalB, preferredTransform: transformB, adjust: adjustB) { layerB.setCropRectangle(crop, at: .zero) }
        let whole = CMTimeRange(start: .zero, duration: total)
        TransitionRender.apply(style, a: layerA, b: layerB, placeA: placeA, placeB: placeB, cropA: cropA, naturalA: naturalA,
                               size: target.storedSize, whole: whole)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: total)
        instruction.backgroundColor = (style == .fadeWhite ? CGColor(red: 1, green: 1, blue: 1, alpha: 1) : CGColor(gray: 0, alpha: 1))
        instruction.layerInstructions = [layerA, layerB]            // the first layer is on top: A fades away over B
        let vc = AVMutableVideoComposition()
        vc.renderSize = target.storedSize
        vc.frameDuration = target.frameDuration
        vc.instructions = [instruction]
        if let p = CMFormatDescriptionGetExtension(target.format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String,
           let t = CMFormatDescriptionGetExtension(target.format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
           let m = CMFormatDescriptionGetExtension(target.format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String {
            vc.colorPrimaries = p; vc.colorTransferFunction = t; vc.colorYCbCrMatrix = m
        }

        let reader = try AVAssetReader(asset: composition)
        let videoOut = AVAssetReaderVideoCompositionOutput(videoTracks: [cvA, cvB], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
        videoOut.videoComposition = vc
        reader.add(videoOut)

        var audioOut: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        if let first = voices.first {
            var (pcm, write) = try await audioSettings(for: first.source)
            if target.hasAudio, let reference = target.audioTrack {
                pcm = CutVerifier.pcmSettings(sampleRate: target.audioRate, channels: target.audioChannels)
                write = try await audioSettings(for: reference).1
            }
            let out = AVAssetReaderAudioMixOutput(audioTracks: voices.map(\.track), audioSettings: pcm)
            let mix = AVMutableAudioMix()
            var parameters: [AVMutableAudioMixInputParameters] = []
            for voice in voices {
                // a stereo voice folded into a mono target: (L + R) / 2, not the mixer's (L + R) / sqrt 2 (see renderSegment)
                let gain: Float = (target.audioChannels < (try await channelCount(of: voice.source)) ? Float(0.5.squareRoot()) : 1) * voice.volume
                let p = AVMutableAudioMixInputParameters(track: voice.track)
                if let fades = voice.fades {
                    // the cross-fade times the cut's own fade, followed in short steps (the product of two ramps is a curve)
                    let seconds = total.seconds, fadesOut = voice.fadesOut
                    FadeEnvelope.apply(fades, volume: gain, to: p, at: .zero, length: seconds, extra: { t in fadesOut ? 1 - t / seconds : t / seconds })
                } else {
                    p.setVolumeRamp(fromStartVolume: voice.fadesOut ? gain : 0, toEndVolume: voice.fadesOut ? 0 : gain, timeRange: CMTimeRange(start: .zero, duration: total))
                }
                parameters.append(p)
            }
            mix.inputParameters = parameters
            out.audioMix = mix
            reader.add(out)
            audioOut = out
            audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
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
        var pairs: [(AVAssetWriterInput, AVAssetReaderOutput)] = [(videoIn, videoOut)]
        if let audioInput, let audioOut { pairs.append((audioInput, audioOut)) }
        await pump(pairs: pairs, videoInput: videoIn, counter: counter, keepVideo: nil, holdLastVideoFrameUntil: length, padAudioUntil: length)
        try stopIfCancelled(reader: reader, writer: writer, url: url)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        writer.endSession(atSourceTime: length)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Rendering failed.", "렌더링에 실패했습니다.")) }
        guard counter.count > 0 else { throw CoreError(tr("Rendering produced no frames.", "렌더링 결과에 프레임이 없습니다.")) }
        return Info(frames: counter.count, hasAudio: audioInput != nil, skippedAudioTracks: 0)
    }
}

public enum TransitionRender {
    /// The picture side of a transition over `whole` (composition time): A is the top layer, B under it, each already
    /// placed with `placeA` / `placeB` in a frame of `size`. Every style ends on B alone. The export and the preview share it.
    public static func apply(_ style: TransitionStyle, a: AVMutableVideoCompositionLayerInstruction, b: AVMutableVideoCompositionLayerInstruction,
                             placeA: CGAffineTransform, placeB: CGAffineTransform, cropA: CGRect?, naturalA: CGSize,
                             size: CGSize, whole: CMTimeRange) {
        let w = size.width, h = size.height
        let half = CMTimeAdd(whole.start, CMTimeMultiplyByRatio(whole.duration, multiplier: 1, divisor: 2))
        func zoom(_ scale: CGFloat) -> CGAffineTransform {
            CGAffineTransform(translationX: -w / 2, y: -h / 2).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: w / 2, y: h / 2))
        }
        switch style {
        case .dissolve:
            a.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: whole)
        case .fadeBlack, .fadeWhite:
            // A goes to black (white) in the first half, B comes out of it in the second
            a.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: CMTimeRange(start: whole.start, end: half))
            a.setOpacity(0, at: half)
            b.setOpacity(0, at: whole.start)
            b.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: CMTimeRange(start: half, end: whole.end))
        case .slideLeft, .slideRight:
            // B pushes A out of the frame
            let dx: CGFloat = style == .slideLeft ? -w : w
            a.setTransformRamp(fromStart: placeA, toEnd: placeA.concatenating(CGAffineTransform(translationX: dx, y: 0)), timeRange: whole)
            b.setTransformRamp(fromStart: placeB.concatenating(CGAffineTransform(translationX: -dx, y: 0)), toEnd: placeB, timeRange: whole)
        case .zoomIn:
            a.setTransformRamp(fromStart: placeA, toEnd: placeA.concatenating(zoom(1.6)), timeRange: whole)
            a.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: whole)
        case .zoomOut:
            a.setTransformRamp(fromStart: placeA, toEnd: placeA.concatenating(zoom(0.5)), timeRange: whole)
            a.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: whole)
        case .wipe:
            // A is cut away from the left edge of the frame to the right, uncovering B. The crop is in A's own pixels,
            // so the frame's rectangles go back through A's placement (a turned video wipes the same way on screen).
            guard abs(placeA.a * placeA.d - placeA.b * placeA.c) > 1e-9 else { a.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: whole); return }
            let inverse = placeA.inverted()
            let natural = CGRect(origin: .zero, size: naturalA)
            let base = cropA ?? natural
            let from = CGRect(x: 0, y: 0, width: w, height: h).applying(inverse).intersection(base)
            var to = CGRect(x: w - 0.5, y: 0, width: 0.5, height: h).applying(inverse).intersection(base)
            if to.isNull { to = CGRect(x: base.maxX, y: base.minY, width: 0, height: base.height) }
            a.setCropRectangleRamp(fromStartCropRectangle: from.isNull ? base : from, toEndCropRectangle: to, timeRange: whole)
        }
    }
}

extension Renderer {
    /// `frames` black frames (at the target's frame rate) in the target's codec, colour and size, without sound (the export leaves
    /// the sound of such a stretch silent). One movie starting at time zero. The pictures are written straight to the encoder
    /// as a black pixel buffer in the encoder's own pixel format, so nothing is decoded.
    static func renderFiller(reference: AVAsset, frames: Int, target: ConformTarget, to url: URL, bitrateScale: Double) async throws -> Info {
        let length = CMTimeMultiply(target.frameDuration, multiplier: Int32(frames))
        let config = try await VideoEncoderConfig.make(for: target.video, format: target.format, bitrateScale: bitrateScale, output: target.output, sourceFrameCount: frames)
        let width = Int(target.storedSize.width), height = Int(target.storedSize.height)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoIn = config.makeInput()
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(videoIn)
        // silent sound in the reference's sound format, so the stretch is a real piece of sound like a dissolve's, not a hole
        var audioIn: AVAssetWriterInput?
        var silentFormat: CMAudioFormatDescription?
        if target.hasAudio, let reference = target.audioTrack {
            let write = try await audioSettings(for: reference).1
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioIn = input
            let channels = UInt32(target.audioChannels)
            var asbd = AudioStreamBasicDescription(mSampleRate: target.audioRate, mFormatID: kAudioFormatLinearPCM,
                                                   mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4 * channels,
                                                   mFramesPerPacket: 1, mBytesPerFrame: 4 * channels, mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &silentFormat)
        }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start rendering.", "렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, config.pixelFormat, nil, &buffer)
        guard let black = buffer, fillBlack(black) else { writer.cancelWriting(); throw CoreError(tr("Couldn't make a black picture in this video format.", "이 영상 형식의 검은 화면을 만들지 못했습니다.")) }
        // colour tags like the target's, so the writer sees the format it was configured for
        func tag(_ key: CFString, _ extensionKey: CFString) {
            if let value = CMFormatDescriptionGetExtension(target.format, extensionKey: extensionKey) { CVBufferSetAttachment(black, key, value, .shouldPropagate) }
        }
        tag(kCVImageBufferColorPrimariesKey, kCMFormatDescriptionExtension_ColorPrimaries)
        tag(kCVImageBufferTransferFunctionKey, kCMFormatDescriptionExtension_TransferFunction)
        tag(kCVImageBufferYCbCrMatrixKey, kCMFormatDescriptionExtension_YCbCrMatrix)

        let counter = Reencoder.FrameCounter()
        final class Cursor: @unchecked Sendable { var next = 0 }
        let cursor = Cursor()
        let waits = FillerWaits()
        // The picture and the silence are fed at the same time, each on its own queue. Fed one after the other (all the
        // picture, then the sound) the writer stops taking picture once it is far ahead of the sound and never asks
        // again: a one-minute stretch hung for good (`EncoderPortTests`, the flaw of BOKKI Encoder `4473680`).
        await cancellable { cancel in
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        guard waits.add(0, done) else { return }
                        videoIn.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.render.filler")) {
                            guard waits.enter(0) else { return }
                            defer { waits.exit(0) }
                            while videoIn.isReadyForMoreMediaData {
                                if cursor.next >= frames || cancel.isSet { videoIn.markAsFinished(); waits.end(0); return }
                                let time = CMTimeMultiply(target.frameDuration, multiplier: Int32(cursor.next))
                                guard adaptor.append(black, withPresentationTime: time) else { waits.endAll(); return }
                                cursor.next += 1
                                counter.increment()
                            }
                        }
                    }
                }
                if let audioIn, let silentFormat {
                    group.addTask {
                        // one second of silence at a time, up to the length of the picture
                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            guard waits.add(1, done) else { return }
                            final class Position: @unchecked Sendable { var at = CMTime.zero }
                            let position = Position()
                            audioIn.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.render.filler.audio")) {
                                guard waits.enter(1) else { return }
                                defer { waits.exit(1) }
                                while audioIn.isReadyForMoreMediaData {
                                    if CMTimeCompare(position.at, length) >= 0 || cancel.isSet { audioIn.markAsFinished(); waits.end(1); return }
                                    let end = CMTimeMinimum(CMTimeAdd(position.at, CMTime(value: 1, timescale: 1)), length)
                                    guard let chunk = silence(from: position.at, to: end, format: silentFormat) else { audioIn.markAsFinished(); waits.end(1); return }
                                    guard audioIn.append(chunk) else { waits.endAll(); return }
                                    position.at = end
                                }
                            }
                        }
                    }
                }
            }
        }
        try stopIfCancelled(reader: nil, writer: writer, url: url)
        writer.endSession(atSourceTime: length)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Rendering failed.", "렌더링에 실패했습니다.")) }
        return Info(frames: counter.count, hasAudio: audioIn != nil, skippedAudioTracks: 0)
    }

    /// Video-range black: luma at its floor, chroma at the middle, in 8- or 10-bit (left-justified in 16 bits) bi-planar 4:2:0.
    private static func fillBlack(_ buffer: CVPixelBuffer) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let eightBit: Set<OSType> = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        // 10-bit 4:2:0, and the 4:2:2 / 4:4:4 a ProRes target is written from (the same two planes of 16-bit words)
        let tenBit = QualityVerifier.sixteenBitLuma
        guard eightBit.contains(format) || tenBit.contains(format), CVPixelBufferGetPlaneCount(buffer) == 2 else { return false }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let full = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
                    kCVPixelFormatType_422YpCbCr10BiPlanarFullRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange].contains(format)
        for plane in 0..<2 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return false }
            let rows = CVPixelBufferGetHeightOfPlane(buffer, plane), stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            if eightBit.contains(format) {
                let value: UInt8 = plane == 0 ? (full ? 0 : 16) : 128
                memset(base, Int32(value), rows * stride)
            } else {
                let value: UInt16 = (plane == 0 ? (full ? 0 : 64) : 512) << 6
                let words = base.bindMemory(to: UInt16.self, capacity: rows * stride / 2)
                for i in 0..<(rows * stride / 2) { words[i] = value }
            }
        }
        return true
    }
}

/// The filler's picture and sound waits. A failed append ends both: the failed writer never asks the other input for
/// data again, and its wait never ended (the same flaw as `PumpLanes` in `Renderer.pump`). A wait ends only while its
/// own block is not running, so nothing appends after the filler has returned.
final class FillerWaits: @unchecked Sendable {
    private let lock = NSLock()
    private var waits: [Int: CheckedContinuation<Void, Never>] = [:]
    private var ended: Set<Int> = []
    private var inside: Set<Int> = []
    private var failed = false
    /// Registers a wait; false (and the wait ended at once) when the writer has already failed.
    func add(_ id: Int, _ wait: CheckedContinuation<Void, Never>) -> Bool {
        lock.lock()
        guard !failed else { lock.unlock(); wait.resume(); return false }
        waits[id] = wait
        lock.unlock()
        return true
    }
    /// The input's block starts; false when its wait has ended.
    func enter(_ id: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !ended.contains(id) else { return false }
        inside.insert(id)
        return true
    }
    /// The input's block returns: an ended wait resumes now.
    func exit(_ id: Int) {
        lock.lock(); inside.remove(id); let wait = takeIfDone(id); lock.unlock()
        wait?.resume()
    }
    func end(_ id: Int) { lock.lock(); ended.insert(id); let wait = takeIfDone(id); lock.unlock(); wait?.resume() }
    func endAll() {
        lock.lock(); failed = true
        let ready = Array(waits.keys).compactMap { id -> CheckedContinuation<Void, Never>? in ended.insert(id); return takeIfDone(id) }
        lock.unlock()
        ready.forEach { $0.resume() }
    }
    /// Under the lock: the wait of `id` when it has ended and its block is not running.
    private func takeIfDone(_ id: Int) -> CheckedContinuation<Void, Never>? {
        guard ended.contains(id), !inside.contains(id) else { return nil }
        return waits.removeValue(forKey: id)
    }
}
