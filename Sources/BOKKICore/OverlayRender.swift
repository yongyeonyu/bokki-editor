import AVFoundation

extension OverlayStyle {
    /// Preview and final render use identical source-time ramps even across deleted portions.
    public func animate(_ layer: AVMutableVideoCompositionLayerInstruction, range: CMTimeRange,
                        sourceStart: CMTime, transform: (OverlayStyle) -> CGAffineTransform) {
        if let frames = keyframes {
            var times = [range.start]
            for frame in frames where frame.time > sourceStart.seconds && frame.time < (sourceStart + range.duration).seconds {
                let t = range.start + CMTime(seconds: frame.time - sourceStart.seconds, preferredTimescale: 60000)
                if t > times.last!, t < range.end { times.append(t) }
            }
            times.append(range.end)
            for (start, end) in zip(times, times.dropFirst()) where end > start {
                let span = CMTimeRange(start: start, end: end)
                let a = evaluated(at: (sourceStart + (start - range.start)).seconds)
                let b = evaluated(at: (sourceStart + (end - range.start)).seconds)
                layer.setTransformRamp(fromStart: transform(a), toEnd: transform(b), timeRange: span)
                layer.setOpacityRamp(fromStartOpacity: Float(a.opacity), toEndOpacity: Float(b.opacity), timeRange: span)
            }
        } else {
            layer.setTransform(transform(self), at: range.start)
            layer.setOpacity(Float(opacity), at: range.start)
        }
    }
}

extension JoinLayout {
    /// The layer transform that draws an overlay: its picture fitted into the canvas like any clip, then scaled about the canvas
    /// centre by `style.scale` and moved so its centre sits at (`centerX`, `centerY`) of the canvas. The canvas is the first clip's frame
    /// (`storedSize` with `transform`), the same frame the base is placed in. Used by the export and by the editor's preview.
    /// The crop of an overlay as a rectangle in the track's own (stored) pixels, or nil without crop. The style's crop is as the picture is seen,
    /// so it goes through the clip's rotation first.
    public static func cropRectangle(naturalSize natural: CGSize, preferredTransform t: CGAffineTransform, style: OverlayStyle) -> CGRect? {
        guard style.isCropped, style.cropLeft + style.cropRight < 0.95, style.cropTop + style.cropBottom < 0.95 else { return nil }
        let seen = CGRect(origin: .zero, size: natural).applying(t)
        let kept = CGRect(x: seen.minX + seen.width * style.cropLeft, y: seen.minY + seen.height * style.cropTop,
                          width: seen.width * (1 - style.cropLeft - style.cropRight), height: seen.height * (1 - style.cropTop - style.cropBottom))
        return kept.applying(t.inverted()).standardized
    }

    public static func overlayTransform(naturalSize natural: CGSize, preferredTransform sourceTransform: CGAffineTransform,
                                        canvasNaturalSize storedSize: CGSize, canvasTransform transform: CGAffineTransform,
                                        style: OverlayStyle) -> CGAffineTransform {
        // source pixels -> canvas display space (the fit transform without its final step back to stored pixels)
        let fit = self.transform(naturalSize: natural, preferredTransform: sourceTransform, targetNaturalSize: storedSize, targetTransform: transform).concatenating(transform)
        let canvas = CGRect(origin: .zero, size: storedSize).applying(transform)
        let centre = CGPoint(x: canvas.midX, y: canvas.midY)
        let target = CGPoint(x: canvas.minX + canvas.width * style.centerX, y: canvas.minY + canvas.height * style.centerY)
        return fit
            .concatenating(CGAffineTransform(translationX: -centre.x, y: -centre.y))
            .concatenating(CGAffineTransform(scaleX: style.scale * style.stretchX, y: style.scale * style.stretchY))
            .concatenating(CGAffineTransform(translationX: target.x, y: target.y))
            .concatenating(transform.inverted())
    }
}

/// Draws the overlays of a plan: the base stretch under each overlay is re-encoded into one clip with the overlay on it, and
/// the base segments around it stay as they were (copies).
enum OverlayPlan {
    /// `segments` is the prepared base (dissolves and gaps already rendered). Returns the new segments, the temporary files to
    /// clean up and the seconds of output that were rendered.
    static func apply(
        to segments: [CutSegment], overlays: [OverlaySegment], target: ConformTarget, assets: SourceAssets
    ) async throws -> (segments: [CutSegment], files: [URL], seconds: Double) {
        var segs = segments
        var files: [URL] = []
        var applied = false
        defer { if !applied { for url in files { try? FileManager.default.removeItem(at: url) } } }
        var rendered = 0.0
        var grids: [SourceRef: FrameGrid] = [:]
        func grid(for source: SourceRef) async throws -> FrameGrid {
            if let hit = grids[source] { return hit }
            let loaded = try await assets.frameGrid(for: source)
            grids[source] = loaded
            return loaded
        }
        func boundaries() -> [CMTime] {
            var cursor = CMTime.zero, result: [CMTime] = []
            for s in segs { result.append(cursor); cursor = CMTimeAdd(cursor, s.duration) }
            result.append(cursor)
            return result
        }
        var starts = boundaries()
        /// The boundary between two segments at output time `t`, splitting a copy at the frame of its own source when `t` falls inside
        /// one. A segment that cannot be split (already rendered, or retimed) is taken whole: the region grows to its start for an
        /// overlay's start (`down`) and to its end for an overlay's end, so an overlay over such a segment is never lost or cut off;
        /// the extra stretch is only re-rendered under it. Returns the index of the first segment after the boundary and its time.
        func boundary(at t: CMTime, down: Bool = true) async throws -> (index: Int, time: CMTime) {
            let total = starts[segs.count]
            if CMTimeCompare(t, .zero) <= 0 { return (0, .zero) }
            if CMTimeCompare(t, total) >= 0 { return (segs.count, total) }
            guard let i = segs.indices.last(where: { CMTimeCompare(starts[$0], t) <= 0 }) else { return (0, .zero) }
            let seg = segs[i]
            let end = CMTimeAdd(starts[i], seg.duration)
            let tick = CMTime(value: 1, timescale: 1200)
            if CMTimeCompare(CMTimeSubtract(t, starts[i]), tick) <= 0 { return (i, starts[i]) }
            if CMTimeCompare(CMTimeSubtract(end, t), tick) <= 0 { return (i + 1, end) }
            // a retimed or already rendered segment can't be cut here: take it whole, in the overlay's direction
            guard seg.speed == 1, !seg.prerendered else { return down ? (i, starts[i]) : (i + 1, end) }
            let g = try await grid(for: seg.source)
            let at = g.nearest(CMTimeAdd(seg.start.cmTime, CMTimeSubtract(t, starts[i])))
            if CMTimeCompare(at, seg.start.cmTime) <= 0 { return (i, starts[i]) }
            if CMTimeCompare(at, seg.end.cmTime) >= 0 { return (i + 1, end) }
            var left = seg, right = seg
            left.end = RationalTime(at); left.transitionOut = nil
            right.start = RationalTime(at)
            // each side keeps its share of the cut's fades (a fade in that the overlay starts inside goes on under it)
            if seg.hasFade {
                let whole = FadeEnvelope.points(of: seg), split = CMTimeSubtract(at, seg.start.cmTime).seconds
                left = FadeEnvelope.piece(left, of: whole, from: 0, to: split)
                right = FadeEnvelope.piece(right, of: whole, from: split, to: seg.duration.seconds)
            }
            segs.replaceSubrange(i...i, with: [left, right])
            starts = boundaries()
            return (i + 1, CMTimeAdd(starts[i], CMTimeSubtract(at, seg.start.cmTime)))
        }

        for overlay in overlays.sorted(by: { ($0.lane, $0.outputStart.seconds) < ($1.lane, $1.outputStart.seconds) }) {
            try Task.checkCancellation()
            let total = starts[segs.count]
            let a = overlay.outputStart.cmTime
            let b = CMTimeMinimum(overlay.outputEnd, total)
            guard CMTimeCompare(b, a) > 0 else { continue }
            let first = try await boundary(at: a, down: true)
            let last = try await boundary(at: b, down: false)
            guard last.index > first.index else { continue }
            let pieces = Array(segs[first.index..<last.index])
            let regionStart = first.time, regionEnd = last.time
            // the overlay starts where the snapped region starts at the earliest; what was before it is skipped
            let insertAt = CMTimeMaximum(CMTimeSubtract(a, regionStart), .zero)
            let skip = CMTimeMaximum(CMTimeSubtract(regionStart, a), .zero)
            let length = CMTimeMinimum(CMTimeSubtract(overlay.duration, skip), CMTimeSubtract(CMTimeSubtract(regionEnd, regionStart), insertAt))
            guard CMTimeCompare(length, .zero) > 0 else { continue }

            let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-overlay-\(UUID().uuidString).mov")
            files.append(url)
            var resolved: [(asset: AVAsset, segment: CutSegment)] = []
            for piece in pieces { resolved.append((try await assets.asset(for: piece.source), piece)) }
            CutExporter.perf(String(format: "overlay at %.3f for %.3f s over %d base piece(s) (%@): region %.3f-%.3f, insert %.3f, skip %.3f, length %.3f", a.seconds, overlay.duration.seconds, pieces.count, pieces.map { $0.prerendered ? "rendered" : String(format: "x%.0f", $0.speed) }.joined(separator: ","), regionStart.seconds, regionEnd.seconds, insertAt.seconds, skip.seconds, length.seconds))
            let info = try await Renderer.renderComposite(
                pieces: resolved, overlayAsset: try await assets.asset(for: overlay.source),
                overlayRange: CMTimeRange(start: CMTimeAdd(overlay.start.cmTime, skip), duration: length), overlayInsertAt: insertAt,
                style: overlay.style, overlayVolume: overlay.volume, target: target, to: url, bitrateScale: Reencoder.bitrateLadder[0])
            guard info.frames > 0 else { throw CoreError(tr("An overlay came out empty.", "오버레이가 비어 있습니다.")) }
            let clipGrid = try await FrameGrid.load(AVURLAsset(url: url), name: url.lastPathComponent)
            segs.replaceSubrange(first.index..<last.index, with: [CutSegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(clipGrid.end), prerendered: true)])
            starts = boundaries()
        }
        // the seconds of output that are rendered now (an overlapping overlay re-renders a stretch, which is not counted twice)
        let ours = Set(files)
        rendered = segs.filter { $0.prerendered && ($0.source.url.map(ours.contains) ?? false) }.reduce(0.0) { $0 + $1.duration.seconds }
        applied = true
        return (segs, files, rendered)
    }
}

extension Renderer {
    /// The base `pieces` one after another with `overlayAsset` drawn over the stretch starting `overlayInsertAt` into them, in the
    /// target's codec, colour, size and frame rate, as one movie starting at time zero. Sound: the pieces' own (at their volume)
    /// plus the overlay's when `overlayVolume` > 0.
    static func renderComposite(
        pieces: [(asset: AVAsset, segment: CutSegment)], overlayAsset: AVAsset, overlayRange: CMTimeRange, overlayInsertAt: CMTime,
        style: OverlayStyle, overlayVolume: Double, target: ConformTarget, to url: URL, bitrateScale: Double
    ) async throws -> Info {
        guard let overlayVideo = try await overlayAsset.loadTracks(withMediaType: .video).first else {
            throw CoreError(tr("The overlay has no video track.", "오버레이에 영상 트랙이 없습니다."))
        }
        let composition = AVMutableComposition()
        guard let cvBase = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let cvTop = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the render.", "렌더링을 준비하지 못했습니다."))
        }

        // base: every piece in turn; a retimed piece is stretched in place
        struct Slot { var range: CMTimeRange; var natural: CGSize; var transform: CGAffineTransform; var fill: Bool?; var adjust: ClipAdjust? }
        var slots: [Slot] = []
        var cursor = CMTime.zero
        var baseAudio: AVMutableCompositionTrack?
        // each piece's gain and fades, on the composite's clock (a cut's fade in or out must not be lost under an overlay or a subtitle)
        var baseGains: [(range: CMTimeRange, gain: Float, fades: [FadePoint])] = []
        for (asset, segment) in pieces {
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw CoreError(tr("No video track to render.", "렌더링할 영상 트랙이 없습니다.")) }
            try cvBase.insertTimeRange(segment.range, of: video, at: cursor)
            if segment.speed != 1 { cvBase.scaleTimeRange(CMTimeRange(start: cursor, duration: segment.sourceDuration), toDuration: segment.duration) }
            slots.append(Slot(range: CMTimeRange(start: cursor, duration: segment.duration), natural: try await video.load(.naturalSize), transform: try await video.load(.preferredTransform), fill: segment.source.fill, adjust: segment.source.adjust))
            if let sound = try await decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) {
                var usable = segment.range
                if let soundRange = try await FrameGrid.soundRange(of: asset) { usable = segment.range.intersection(soundRange) }
                if !usable.isEmpty, usable.duration.seconds > 0.001 {
                    if baseAudio == nil { baseAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
                    let offset = CMTimeSubtract(usable.start, segment.range.start)
                    let at = segment.speed == 1 ? CMTimeAdd(cursor, offset) : CMTimeAdd(cursor, retimedLength(offset, speed: segment.speed))
                    try baseAudio?.insertTimeRange(usable, of: sound, at: at)
                    if segment.speed != 1 { baseAudio?.scaleTimeRange(CMTimeRange(start: at, duration: usable.duration), toDuration: segment.speed == 1 ? usable.duration : retimedLength(usable.duration, speed: segment.speed)) }
                    baseGains.append((CMTimeRange(start: cursor, duration: segment.duration), Float(segment.volume), FadeEnvelope.points(of: segment)))
                }
            }
            cursor = CMTimeAdd(cursor, segment.duration)
        }
        let total = cursor
        let frameCount = Int((total.seconds / target.frameDuration.seconds).rounded())
        let config = try await VideoEncoderConfig.make(for: target.video, format: target.format, bitrateScale: bitrateScale, output: target.output, sourceFrameCount: frameCount)
        // a sped-up piece needs a finer timescale than the source's (see `fineTimescale`)
        let fine = config.fineTimescale(speed: pieces.map(\.segment.speed).max() ?? 1)
        if fine != config.timescale { cvBase.naturalTimeScale = fine }

        // overlay on its own track
        let overlayWindow = CMTimeRange(start: overlayInsertAt, duration: overlayRange.duration)
        try cvTop.insertTimeRange(overlayRange, of: overlayVideo, at: overlayInsertAt)
        var topAudio: AVMutableCompositionTrack?
        if overlayVolume > 0, let sound = try await decodableAudioTrack(in: try await overlayAsset.loadTracks(withMediaType: .audio)) {
            var usable = overlayRange
            if let soundRange = try await FrameGrid.soundRange(of: overlayAsset) { usable = overlayRange.intersection(soundRange) }
            if !usable.isEmpty, usable.duration.seconds > 0.001, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(usable, of: sound, at: CMTimeAdd(overlayInsertAt, CMTimeSubtract(usable.start, overlayRange.start)))
                topAudio = track
            }
        }

        // the picture: per piece a plain base layer; inside the overlay window the overlay layer on top of it
        let overlayNatural = try await overlayVideo.load(.naturalSize), overlayPreferred = try await overlayVideo.load(.preferredTransform)
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        for slot in slots {
            let base = slot.range
            let overlap = base.intersection(overlayWindow)
            var parts: [(CMTimeRange, Bool)] = []
            if overlap.isEmpty { parts = [(base, false)] } else {
                if CMTimeCompare(overlap.start, base.start) > 0 { parts.append((CMTimeRange(start: base.start, end: overlap.start), false)) }
                parts.append((overlap, true))
                if CMTimeCompare(overlap.end, base.end) < 0 { parts.append((CMTimeRange(start: overlap.end, end: base.end), false)) }
            }
            for (range, withOverlay) in parts {
                let baseLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: cvBase)
                baseLayer.setTransform(target.layerTransform(forSource: slot.natural, transform: slot.transform, clipFill: slot.fill, adjust: slot.adjust), at: range.start)
                if let crop = JoinLayout.cropRectangle(naturalSize: slot.natural, preferredTransform: slot.transform, adjust: slot.adjust) { baseLayer.setCropRectangle(crop, at: range.start) }
                var layers: [AVVideoCompositionLayerInstruction] = [baseLayer]
                if withOverlay {
                    let top = AVMutableVideoCompositionLayerInstruction(assetTrack: cvTop)
                    style.animate(top, range: range, sourceStart: overlayRange.start + (range.start - overlayInsertAt)) { pose in
                        JoinLayout.overlayTransform(naturalSize: overlayNatural, preferredTransform: overlayPreferred,
                                                    canvasNaturalSize: target.storedSize, canvasTransform: target.transform, style: pose)
                    }
                    if let crop = JoinLayout.cropRectangle(naturalSize: overlayNatural, preferredTransform: overlayPreferred, style: style) { top.setCropRectangle(crop, at: range.start) }
                    layers = [top, baseLayer]                          // the first layer is the topmost
                }
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = range
                instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
                instruction.layerInstructions = layers
                instructions.append(instruction)
            }
        }
        // The instructions must cover the composition to its last tick: a retimed base piece's sound is stretched to a length
        // rounded on its own, a hair longer than the picture, and an instruction list that stops short of the composition's
        // end is an invalid video composition (-11841). The last instruction runs on to the end; the writer stops at `total`.
        if let last = instructions.last as? AVMutableVideoCompositionInstruction, CMTimeCompare(composition.duration, last.timeRange.end) > 0 {
            last.timeRange = CMTimeRange(start: last.timeRange.start, end: composition.duration)
        }
        let vc = AVMutableVideoComposition()
        vc.renderSize = target.storedSize
        vc.frameDuration = target.frameDuration
        vc.instructions = instructions
        if let p = CMFormatDescriptionGetExtension(target.format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String,
           let t = CMFormatDescriptionGetExtension(target.format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
           let m = CMFormatDescriptionGetExtension(target.format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String {
            vc.colorPrimaries = p; vc.colorTransferFunction = t; vc.colorYCbCrMatrix = m
        }
        CutExporter.perf("composite: render \(Int(target.storedSize.width))x\(Int(target.storedSize.height)) frame \(target.frameDuration.value)/\(target.frameDuration.timescale), base \(slots.count) piece(s) \(slots.map { String(format: "%.3f+%.3f", $0.range.start.seconds, $0.range.duration.seconds) }), overlay \(overlayNatural.debugDescription) at \(overlayInsertAt.seconds) for \(overlayRange.duration.seconds) s, instructions \(instructions.map { String(format: "%.3f+%.3f", $0.timeRange.start.seconds, $0.timeRange.duration.seconds) }), composition \(composition.duration.seconds) s")
        let reader = try AVAssetReader(asset: composition)
        let videoOut = AVAssetReaderVideoCompositionOutput(videoTracks: [cvBase, cvTop], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: config.pixelFormat])
        videoOut.videoComposition = vc
        videoOut.alwaysCopiesSampleData = false
        reader.add(videoOut)

        // the sound: the pieces' own and the overlay's (when on), in the reference's sound format
        var audioOut: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        let audioTracks = [baseAudio, topAudio].compactMap { $0 }
        if target.hasAudio, let reference = target.audioTrack, !audioTracks.isEmpty {
            let pcm = CutVerifier.pcmSettings(sampleRate: target.audioRate, channels: target.audioChannels)
            let write = try await audioSettings(for: reference).1
            let out = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcm)
            let mix = AVMutableAudioMix()
            var parameters: [AVMutableAudioMixInputParameters] = []
            if let baseAudio {
                let p = AVMutableAudioMixInputParameters(track: baseAudio)
                for piece in baseGains {
                    // the same ramps as a cut rendered on its own (`volumeMix`), or the piece's share of its cut's fades
                    FadeEnvelope.apply(piece.fades, volume: piece.gain, to: p, at: piece.range.start, length: piece.range.duration.seconds)
                }
                parameters.append(p)
            }
            if let topAudio {
                let p = AVMutableAudioMixInputParameters(track: topAudio)
                p.setVolume(Float(overlayVolume), at: .zero)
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
        let videoIn = config.makeInput(timescale: fine)
        writer.add(videoIn)
        if let audioInput { audioInput.expectsMediaDataInRealTime = false; writer.add(audioInput) }
        guard reader.startReading() else {
            CutExporter.perf("composite: reader failed \(String(describing: reader.error))")
            throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다."))
        }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start rendering.", "렌더링을 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        let counter = Reencoder.FrameCounter()
        var pairs: [(AVAssetWriterInput, AVAssetReaderOutput)] = [(videoIn, videoOut)]
        if let audioInput, let audioOut { pairs.append((audioInput, audioOut)) }
        await pump(pairs: pairs, videoInput: videoIn, counter: counter, keepVideo: nil, holdLastVideoFrameUntil: total, padAudioUntil: total, trimAudioAt: total)
        try stopIfCancelled(reader: reader, writer: writer, url: url)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the video to render.", "렌더링할 영상을 읽지 못했습니다.")) }
        writer.endSession(atSourceTime: total)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Rendering failed.", "렌더링에 실패했습니다.")) }
        guard counter.count > 0 else { throw CoreError(tr("Rendering produced no frames.", "렌더링 결과에 프레임이 없습니다.")) }
        return Info(frames: counter.count, hasAudio: audioInput != nil, skippedAudioTracks: 0)
    }
}
