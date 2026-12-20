import AVFoundation

/// Writes an `EditPlan` as a new movie without re-encoding.
///
/// Kept ranges are placed on an `AVMutableComposition` and written with the passthrough preset.
/// For a cut that starts between keyframes AVFoundation keeps the samples from the previous keyframe
/// (flagged DoNotDisplay) and hides them with an edit list, so the cut is frame-exact while every
/// stored sample stays byte-identical to the original. Several segments become several edit-list
/// entries over one continuous sample table.
public enum CutExporter {
    /// Returns human-readable notes about anything that could not be carried over (never silent loss).
    @discardableResult
    public static func export(
        plan: EditPlan,
        destination: URL,
        container: OutputContainer = .mov,
        options: ExportOptions = ExportOptions(),
        provider: SourceAssetProvider = FileSourceProvider(),
        progress: @escaping @Sendable (Double) -> Void,
        onRenderedReference: (@Sendable (Int, [QualityVerifier.Reference]) -> Void)? = nil
    ) async throws -> [String] {
        guard !plan.segments.isEmpty else { throw CoreError(tr("There is nothing to export.", "내보낼 구간이 없습니다.")) }
        for s in plan.segments {
            guard CMTimeCompare(s.start.cmTime, .zero) >= 0, CMTimeCompare(s.end.cmTime, s.start.cmTime) > 0 else {
                throw CoreError(tr("Invalid segment start/end in \(s.source.displayName)", "구간의 시작/끝이 올바르지 않습니다: \(s.source.displayName)"))
            }
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw CoreError(tr("The output file already exists: \(destination.path)", "출력 파일이 이미 존재합니다: \(destination.path)"))
        }
        let sources = plan.sources
        let assets = SourceAssets(provider: provider)
        // The reference clip (the format with the most kept footage) sets the output format and is copied as is.
        guard let join = try await Compatibility.analyse(plan.originalSources, weights: plan.sourceWeights, provider: provider) else {
            throw CoreError(tr("There is nothing to export.", "내보낼 구간이 없습니다."))
        }
        let reference = join.reference, issues = join.issues
        var conform = Set<SourceRef>()
        if options.output != nil {
            conform = Set(plan.sources)                      // a chosen canvas or preset: nothing can stay a stream copy
        } else if !issues.isEmpty {
            guard options.conformJoins, issues.allSatisfy(\.isConformable) else {
                throw CoreError(tr("These videos can't be joined without re-encoding.\n", "무손실로 이어붙일 수 없는 조합입니다.\n") + issues.map(\.message).joined(separator: "\n"))
            }
            conform = Set(issues.map(\.source))
        }
        conform.formUnion(plan.sources.filter(\.isAdjusted))     // a turned, mirrored or cropped clip cannot stay a stream copy
        let grids = try await loadGrids(plan, assets: assets)
        try requireFrameAligned(plan, grids: grids)
        let resolved = ExportPlanner.resolve(plan: plan, grids: grids, options: options, conform: conform)
        if options.copyOnly, let reason = copyObstacle(plan: plan, options: options, resolved: resolved, issues: issues) {
            throw CoreError(reason)
        }
        if options.requireCleanCuts && resolved.contains(where: { $0.privacyUnavailable }) {
            throw CoreError(tr("Cannot safely copy the cut. Render this section instead.", "지운 장면을 안전하게 제외하려면 해당 구간을 다시 만들어야 합니다."))
        }
        let target: ConformTarget? = conform.isEmpty ? nil : try await ConformTarget.make(asset: try await assets.asset(for: reference), output: options.output)
        // before anything is rendered: room for the result and the intermediate files, and an encoder for every cut that is re-encoded
        try checkFreeSpace(need: try await spaceNeeded(resolved, assets: assets), destination: destination)
        try await requireReencodable(resolved, assets: assets, target: target)

        // An AVMutableComposition can stretch the final decode sample of an
        // untouched B-frame MOV. Keep its original timing tables and payloads.
        if container == .mov, resolved.count == 1, let item = resolved.first,
           let range = item.copy, let grid = grids[reference], range.start == .zero, range.end == grid.end,
           plan.cameraSource == reference, plan.subtitles.isEmpty,
           copyObstacle(plan: plan, options: options, resolved: resolved, issues: issues) == nil,
           let original = try await assets.asset(for: reference) as? AVURLAsset,
           try await original.load(.duration) == range.end,
           isLocalQuickTime(original.url) {
            try Task.checkCancellation()
            try await Remuxer.remux(source: original.url, destination: destination, container: .mov, progress: progress)
            do {
                try Task.checkCancellation()
                let sourceTags = try await original.load(.metadata)
                let written = AVURLAsset(url: destination)
                try await BokkiCapture.verifyMovieMetadata(sourceTags, in: written)
                if options.copyOnly { try await verifyCopiedFormat(source: original, written: written) }
                try Task.checkCancellation()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
            return []
        }

        // Everything that cannot be a plain copy is rendered into intermediate files first:
        //  - head: the first GOP of a mid-GOP cut (privacy cut)
        //  - full: a retimed or forced-fallback segment, picture and sound together
        //  - audio: a volume change or mute (the picture stays a copy)
        // Intermediate assets are kept alive until the export finishes: composition tracks reference them.
        var tempFiles: [URL] = []
        var headAssets: [Int: [(AVURLAsset, CMTime)]] = [:]
        var tailAssets: [Int: [(AVURLAsset, CMTime)]] = [:]
        var fullAssets: [Int: Rendered] = [:]
        var audioAssets: [Int: AVURLAsset] = [:]
        // BOKKI_KEEP_TEMP=1 keeps the intermediate renders for inspection (debugging only).
        defer { if ProcessInfo.processInfo.environment["BOKKI_KEEP_TEMP"] == nil { for url in tempFiles { try? FileManager.default.removeItem(at: url) } } }
        var notes: [String] = []
        var reencodedSeconds = 0.0, renderedSeconds = 0.0
        // Progress while the cuts are re-encoded (this used to stay at 0 % until the final write): the frames the renders
        // write, against the frames the plan re-encodes. The final write then takes the last tenth.
        let renderFrames = resolved.reduce(0) { sum, item in
            guard let grid = grids[item.segment.source] else { return sum }
            func frames(in range: CMTimeRange) -> Int { grid.frameTimes(in: range).count }
            return sum + (item.head.map(frames) ?? 0) + (item.tail.map(frames) ?? 0) + (item.renderAll ? Renderer.keptCount(frames(in: item.segment.range), speed: item.segment.speed) : 0)
        }
        // the reference grids of every sped-up cut are kept until the verification: their sampling is set so all fit a fixed budget
        let referenced = resolved.filter { $0.renderAll && !$0.conform && $0.segment.speed > 1 }
        var widest = (width: 0, height: 0)
        for source in Set(referenced.map(\.segment.source)) {
            if let video = try await assets.asset(for: source).loadTracks(withMediaType: .video).first {
                let size = try await video.load(.naturalSize)
                widest = (max(widest.width, Int(size.width)), max(widest.height, Int(size.height)))
            }
        }
        let referencePlan = QualityVerifier.referencePlan(cuts: referenced.count, width: widest.width, height: widest.height)
        let meter = ProgressMeter(total: renderFrames, report: progress)
        let finalShare = renderFrames > 0 ? 0.1 : 1.0
        try await Reencoder.$frameTick.withValue({ meter.tick() }) {
        try await Reencoder.$frameUntick.withValue({ meter.untick($0) }) {
        for (index, item) in resolved.enumerated() {
            try Task.checkCancellation()   // between cuts: a cancelled export does not start the next render
            let source = try await assets.asset(for: item.segment.source)
            if let head = item.head {
                debugLog("render head \(head.start.seconds)..\(head.end.seconds)")
                let urls: [(url: URL, duration: CMTime)], stats: QualityVerifier.Stats, scale: Double
                // variable-rate footage (slow motion): the re-encoded head goes onto the frame grid of the source's rate
                var gridRate: Double? = nil
                if let g = grids[item.segment.source], g.isVariableRate, let v = try await source.loadTracks(withMediaType: .video).first {
                    gridRate = Double(try await v.load(.nominalFrameRate))
                }
                do { (urls, stats, scale) = try await renderHead(source: source, head: head, gridRate: gridRate) }
                catch let error as CoreError { throw PrivacyHeadError(segment: index, detail: error.message) }
                debugLog("head ok: \(stats.frames) frames psnr \(stats.averagePSNR) min \(stats.minimumPSNR) scale \(scale) in \(urls.count) piece(s)")
                tempFiles.append(contentsOf: urls.map { $0.url })
                headAssets[index] = urls.map { (AVURLAsset(url: $0.url), $0.duration) }
                reencodedSeconds += head.duration.seconds
                if scale > Reencoder.bitrateLadder[0] {
                    notes.append(String(format: tr("A cut start needed a higher re-encode quality (PSNR %.1f dB).", "컷 시작 부분은 더 높은 화질로 재인코딩했습니다 (PSNR %.1f dB)."), stats.averagePSNR))
                }
            }
            if let tail = item.tail {
                // the end of a cut that stops inside a B-frame reorder group (see `ExportPlanner.withCleanEnd`)
                debugLog("render tail \(tail.start.seconds)..\(tail.end.seconds)")
                let urls: [(url: URL, duration: CMTime)]
                do { (urls, _, _) = try await renderHead(source: source, head: tail, sliver: 0.001) }
                catch let error as CoreError { throw PrivacyHeadError(segment: index, detail: error.message) }
                tempFiles.append(contentsOf: urls.map { $0.url })
                tailAssets[index] = urls.map { (AVURLAsset(url: $0.url), $0.duration) }
                reencodedSeconds += tail.duration.seconds
            }
            if item.renderAll {
                debugLog("render segment \(index): speed \(item.segment.speed)")
                var rendered = try await renderFull(source: source, segment: item.segment, conform: item.conform ? target : nil, grid: grids[item.segment.source],
                                                    references: referencePlan)
                let (info, stats, references) = (rendered.info, rendered.stats, rendered.references)
                if !references.isEmpty { onRenderedReference?(index, references) }
                tempFiles.append(contentsOf: rendered.pieces.map(\.url))
                if let audio = rendered.audio { tempFiles.append(audio.url) }
                // Some players decode adjacent audio in a MOV empty edit. Put actual silent packets
                // under an inserted photo or map, in the reference microphone's format.
                if item.segment.source.id.hasPrefix(ClipRef.imagePrefix), !info.hasAudio,
                   let referenceAudio = target?.audioTrack, let picture = rendered.pieces.first {
                    let quiet = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-still-audio-\(UUID().uuidString).mov")
                    tempFiles.append(quiet)
                    guard let video = try await picture.asset.loadTracks(withMediaType: .video).first else {
                        throw CoreError(tr("Photo scene missing.", "사진 장면을 찾지 못했어요."))
                    }
                    try await TimelapseBaker.addSilence(to: picture.url, like: referenceAudio, length: item.segment.duration,
                                                       timescale: try await video.load(.naturalTimeScale), writing: quiet)
                    rendered.audio = (quiet, AVURLAsset(url: quiet))
                }
                fullAssets[index] = rendered
                renderedSeconds += item.segment.duration.seconds
                if info.skippedAudioTracks > 0, item.segment.speed != 1 || item.segment.volume != 1 || item.conform {
                    notes.append(tr("Extra audio tracks (such as spatial audio) were silenced in a cut that was re-encoded with a changed speed, volume or format.", "속도·볼륨·형식을 바꿔 재인코딩한 컷에서는 추가 오디오 트랙(공간 오디오 등)이 무음 처리됩니다."))
                }
                debugLog("segment ok: \(info.frames) frames psnr \(stats.averagePSNR)")
            } else if item.renderAudio {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-audio-\(UUID().uuidString).mov")
                tempFiles.append(url)
                try await Renderer.renderAudio(asset: source, range: item.segment.range, volume: item.segment.volume, fadeIn: item.segment.fadeIn, fadeOut: item.segment.fadeOut, shape: item.segment.fadeShape, to: url)
                audioAssets[index] = AVURLAsset(url: url)
                if try await source.loadTracks(withMediaType: .audio).count > 1 {
                    notes.append(tr("Extra audio tracks (such as spatial audio) are silenced in a cut whose volume changed.", "볼륨을 바꾼 컷에서는 추가 오디오 트랙(공간 오디오 등)이 무음 처리됩니다."))
                }
            }
        }
        }
        }
        if renderedSeconds > 0 {
            notes.append(tr("Camera data tracks (timed metadata) are not carried in re-encoded cuts.", "재인코딩한 컷에는 카메라 데이터 트랙(시간 메타데이터)이 포함되지 않습니다."))
            notes.append(String(format: tr("%.2f s was re-encoded (speed change or fallback) at the source's codec, size and color with very high quality; the rest is an exact copy.", "%.2f초는 원본과 같은 코덱·크기·색으로 매우 높은 화질로 재인코딩했고(속도 변경 또는 대체 경로), 나머지는 그대로 복사했습니다."), renderedSeconds))
        }
        let unavailable = Set(resolved.filter(\.privacyUnavailable).map { $0.segment.source.displayName })
        if !unavailable.isEmpty {
            let names = unavailable.sorted().joined(separator: ", ")
            notes.append(tr("Privacy cut isn't available for \(names) (its frames are stored out of order). Footage just before a cut may remain hidden in the file.", "\(names)에는 프라이버시 컷을 적용할 수 없습니다 (프레임이 순서대로 저장되지 않음). 컷 바로 앞 장면이 파일에 숨은 채 남아 있을 수 있습니다."))
        }
        if reencodedSeconds > 0 {
            notes.append(String(format: tr("Privacy cut: %.2f s at the start of cuts was re-encoded so deleted footage doesn't stay in the file; the rest is an exact copy.", "프라이버시 컷: 지운 장면이 파일에 남지 않도록 컷 시작 %.2f초를 재인코딩했고, 나머지는 그대로 복사했습니다."), reencodedSeconds))
        }

        let copyMetadataTracks: Bool
        if container == .mov {
            copyMetadataTracks = join.sameMetadataLayout
            if !copyMetadataTracks { notes.append(tr("The videos have different auxiliary metadata tracks, so those tracks (mebx) were not copied.", "영상마다 보조 메타데이터 트랙 구성이 달라 보조 트랙(mebx)은 복사하지 않았습니다.")) }
        } else {
            copyMetadataTracks = false
            notes.append(tr("MP4 output can't hold capture metadata or auxiliary tracks (mebx).", "MP4 출력에는 촬영 메타데이터와 보조 트랙(mebx)이 담기지 않습니다."))
        }

        var tracksBySource: [SourceRef: [AVMediaType: [AVAssetTrack]]] = [:]
        var skipped = Set<String>()
        for source in sources {
            let asset = try await assets.asset(for: source)
            var byType: [AVMediaType: [AVAssetTrack]] = [:]
            for type in [AVMediaType.video, .audio] + (copyMetadataTracks ? [.metadata] : []) {
                byType[type] = try await asset.loadTracks(withMediaType: type)
            }
            tracksBySource[source] = byType
            // Anything else in the source (timecode, depth, ...) is not copied: say so instead of dropping it silently.
            for track in try await asset.load(.tracks) where ![.video, .audio, .metadata].contains(track.mediaType) {
                skipped.insert(track.mediaType.rawValue)
            }
        }
        if !skipped.isEmpty {
            notes.append(tr("Tracks that were not copied: \(skipped.sorted().joined(separator: ", ")).", "복사하지 않은 트랙: \(skipped.sorted().joined(separator: ", "))."))
        }

        let composition = AVMutableComposition()
        let template = tracksBySource[reference]!
        var pairs: [(type: AVMediaType, index: Int, track: AVMutableCompositionTrack)] = []
        for type in [AVMediaType.video, .audio, .metadata] {
            for (index, source) in (template[type] ?? []).enumerated() {
                guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                if type == .video {
                    // a chosen frame (canvas or preset) is rendered upright into its own size, so the file must not carry the
                    // reference clip's rotation on top of it (a portrait phone clip came out lying on its side)
                    track.preferredTransform = options.output == nil ? try await source.load(.preferredTransform) : .identity
                    // a chosen frame rate needs a clock that holds it: the saved track counted in the first clip's 600 ticks
                    track.naturalTimeScale = ConformTarget.clock(holding: options.output?.frameRate, from: try await source.load(.naturalTimeScale))
                }
                if let tag = try? await source.load(.extendedLanguageTag) { track.extendedLanguageTag = tag }
                pairs.append((type, index, track))
            }
        }

        // Append complete, contiguous output runs in one AVFoundation call per
        // track. A failed batch inserts nothing, so the usual loop can retry it.
        // Partial sound, delayed tracks and timed metadata keep their own offsets.
        var batched = Set<CMPersistentTrackID>()
        if sources.count == 1, resolved.count >= 3, resolved.allSatisfy({
            !$0.renderAll && $0.head == nil && $0.tail == nil && $0.copy == $0.segment.range
                && $0.segment.range.duration == $0.segment.duration
        }) {
            let ranges = resolved.map { NSValue(timeRange: $0.segment.range) }
            for pair in pairs {
                try Task.checkCancellation()
                guard let source = template[pair.type]?[safe: pair.index] else { continue }
                if pair.type == .audio {
                    guard audioAssets.isEmpty, !resolved.contains(where: { $0.renderAudio }) else { continue }
                    let edits = try await source.load(.segments).filter { !$0.isEmpty }
                    guard edits.count == 1, let present = edits.first?.timeMapping.target,
                          resolved.allSatisfy({ present.start <= $0.segment.range.start && $0.segment.range.end <= present.end }) else { continue }
                } else if pair.type != .video || pair.index != 0 { continue }
                do {
                    try pair.track.insertTimeRanges(ranges, of: Array(repeating: source, count: ranges.count), at: .zero)
                    batched.insert(pair.track.trackID)
                } catch {
                    try Task.checkCancellation()
                }
            }
        }

        var cursor = CMTime.zero
        for (index, item) in resolved.enumerated() {
            let segment = item.segment
            let byType = tracksBySource[segment.source]!
            for pair in pairs where !batched.contains(pair.track.trackID) {
                let firstVideo = pair.type == .video && pair.index == 0
                let firstAudio = pair.type == .audio && pair.index == 0

                // A rendered segment brings its own picture and sound; other tracks are not carried for it.
                if item.renderAll {
                    if let rendered = fullAssets[index], firstVideo {
                        // the picture pieces one after another (one piece for a cut rendered whole)
                        var at = cursor, left = segment.duration
                        for piece in rendered.pieces where CMTimeCompare(left, .zero) > 0 {
                            guard let track = try await piece.asset.loadTracks(withMediaType: .video).first else { continue }
                            let available = try await track.load(.timeRange).duration
                            let take = CMTimeMinimum(CMTimeMinimum(piece.duration, available), left)
                            try pair.track.insertTimeRange(CMTimeRange(start: .zero, duration: take), of: track, at: at)
                            at = CMTimeAdd(at, take); left = CMTimeSubtract(left, take)
                        }
                    } else if let rendered = fullAssets[index], firstAudio, let asset = rendered.audio?.asset ?? rendered.pieces.first?.asset,
                              let track = try await asset.loadTracks(withMediaType: .audio).first {
                        let available = try await track.load(.timeRange).duration
                        try pair.track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(segment.duration, available)), of: track, at: cursor)
                    }
                    // Extra audio (spatial) is passed through on the unchanged timeline; a speed change can't stretch it, so it stays silent.
                    // A changed volume or a conformed (other-format) clip cannot be passed through untouched either.
                    let passThrough = pair.type == .audio && !firstAudio && segment.speed == 1 && segment.volume == 1 && !segment.hasFade && !item.conform
                    // a clip without that extra track (another recording) just leaves a silent gap on it
                    if !passThrough || byType[pair.type]?[safe: pair.index] == nil {
                        // an empty stretch keeps the track in the file (silent), so the output has the same tracks as the source
                        if pair.type == .audio, !firstAudio { try pair.track.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: segment.duration)) }
                        continue
                    }
                }
                if item.renderAudio, pair.type == .audio {
                    if firstAudio, let asset = audioAssets[index], let track = try await asset.loadTracks(withMediaType: .audio).first {
                        let available = try await track.load(.timeRange).duration
                        try pair.track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(segment.duration, available)), of: track, at: cursor)
                    }
                    // the extra tracks of a volume-changed cut stay in the file, silent
                    if !firstAudio { try pair.track.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: segment.duration)) }
                    continue
                }

                guard let source = byType[pair.type]?[safe: pair.index] else {
                    // a rendered dissolve has no extra audio or metadata tracks: those stay silent for its few frames
                    if segment.prerendered { continue }
                    throw CoreError(tr("\(segment.source.displayName) has no \(pair.type.rawValue) track \(pair.index + 1).", "\(segment.source.displayName)에 \(pair.type.rawValue) 트랙 \(pair.index + 1)이 없습니다."))
                }
                if firstVideo {
                    var at = cursor
                    if item.head != nil, let pieces = headAssets[index] {
                        // The re-encoded head is one or more pieces, placed one after another on the PLANNED times: each piece starts
                        // where the plan says, not where the previous file ended, so a tick of rounding per piece cannot add up.
                        var planned = cursor
                        for (piece, length) in pieces {
                            let rendered = try await piece.loadTracks(withMediaType: .video)[0]
                            let available = try await rendered.load(.timeRange).duration
                            // exactly the piece's length: the re-encoder holds its last picture a little past it
                            let take = CMTimeMinimum(length, available)
                            if CMTimeCompare(planned, at) > 0 {
                                // a piece that came out short leaves a few ticks of gap before the next one
                                try pair.track.insertEmptyTimeRange(CMTimeRange(start: at, end: planned))
                                at = planned
                            }
                            debugLog("insert head piece: take \(take.seconds) at \(planned.seconds)")
                            try pair.track.insertTimeRange(CMTimeRange(start: .zero, duration: take), of: rendered, at: planned)
                            at = CMTimeAdd(planned, take)
                            planned = CMTimeAdd(planned, length)
                        }
                    }
                    if let copy = item.copy {
                        // The copy stays on its planned time. A re-encoded head that came out a tick short (the file keeps whole
                        // movie ticks) leaves that tick as a gap, instead of pulling the copy, and the sound after it, early.
                        if let head = item.head {
                            let planned = CMTimeAdd(cursor, head.duration)
                            if CMTimeCompare(planned, at) > 0 {
                                try pair.track.insertEmptyTimeRange(CMTimeRange(start: at, end: planned))
                                at = planned
                            }
                        }
                        debugLog("insert copy \(copy.start.seconds)..\(copy.end.seconds) at \(at.seconds)")
                        try pair.track.insertTimeRange(copy, of: source, at: at)
                        at = CMTimeAdd(at, copy.duration)
                    }
                    if let pieces = tailAssets[index] {
                        // the re-encoded tail on its planned times, after the head and the copy
                        var planned = CMTimeAdd(cursor, CMTimeAdd(item.headDuration, item.copy?.duration ?? .zero))
                        for (piece, length) in pieces {
                            let rendered = try await piece.loadTracks(withMediaType: .video)[0]
                            let take = CMTimeMinimum(length, try await rendered.load(.timeRange).duration)
                            if CMTimeCompare(planned, at) > 0 { try pair.track.insertEmptyTimeRange(CMTimeRange(start: at, end: planned)) }
                            try pair.track.insertTimeRange(CMTimeRange(start: .zero, duration: take), of: rendered, at: planned)
                            at = CMTimeAdd(planned, take)
                            planned = CMTimeAdd(planned, length)
                        }
                    }
                    // a re-encoded head that came out short at the end of the segment keeps its tick as a gap, so the length is the plan's
                    let segmentEnd = CMTimeAdd(cursor, segment.duration)
                    if item.head != nil || item.tail != nil, CMTimeCompare(segmentEnd, at) > 0 {
                        try pair.track.insertEmptyTimeRange(CMTimeRange(start: at, end: segmentEnd))
                    }
                } else {
                    // A track may start a little after the segment (iPhone audio often begins ~1 ms after time 0).
                    // Insert only what exists, shifted by the same amount, so the gap stays and sync is unchanged.
                    // The track's own edit list says where its media really is on the movie timeline.
                    let mapped = try await source.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
                    let present = mapped.isEmpty ? try await source.load(.timeRange)
                        : CMTimeRange(start: mapped.first!.start, end: mapped.last!.end)
                    let overlap = segment.range.intersection(present)
                    guard !overlap.isEmpty else { continue }
                    // The output stores gaps in whole 1/600 s; use the nearest tick (error at most 0.83 ms, constant, no drift).
                    let offset = CMTimeConvertScale(CMTimeSubtract(overlap.start, segment.range.start), timescale: 600, method: .roundHalfAwayFromZero)
                    let at = CMTimeAdd(cursor, offset)
                    // Fill the whole stretch up to the segment end (the next segment starts there; a gap shorter than a tick
                    // would be dropped and pull everything after it a tick early), using source sound just past the cut if needed.
                    let room = CMTimeSubtract(CMTimeAdd(cursor, segment.duration), at)
                    let length = CMTimeMinimum(room, CMTimeSubtract(present.end, overlap.start))
                    guard CMTimeCompare(length, .zero) > 0 else { continue }
                    try pair.track.insertTimeRange(CMTimeRange(start: overlap.start, duration: length), of: source, at: at)
                }
            }
            cursor = CMTimeAdd(cursor, segment.duration)
        }

        debugLog("composition built: \(composition.tracks.map { $0.mediaType.rawValue }) duration \(composition.duration.seconds)")
        try Task.checkCancellation()
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw CoreError(tr("Couldn't create the export session.", "내보내기 세션을 만들 수 없습니다."))
        }
        session.outputURL = destination
        session.outputFileType = container.fileType
        session.shouldOptimizeForNetworkUse = false
        var movieTags: [AVMetadataItem] = []
        if container == .mov {
            var items = try await assets.asset(for: reference).load(.metadata)
            if let camera = plan.cameraSource, camera != reference, plan.cameraPictureRendered {
                let original = try await assets.asset(for: camera).load(.metadata)
                items = await BokkiCapture.cameraItems(original)
            }
            let pictureRendered = resolved.contains { $0.renderAll || $0.head != nil || $0.tail != nil }
            movieTags = await BokkiCapture.movieMetadata(items, plan: plan, pictureRendered: pictureRendered)
            session.metadata = movieTags
        }

        do {
            // the final write takes the last tenth when cuts were re-encoded first (they reported 0 ... 0.9)
            try await runExport(session, to: destination, as: container.fileType, progress: { progress(1 - finalShare + finalShare * $0) })
            // Only a rendered prefix followed by a complete, untouched clip. Keep real trim
            // edits, copy-only exports and other track layouts exactly as AVFoundation wrote them.
            if container == .mov, !options.copyOnly, resolved.count > 1,
               resolved.dropLast().allSatisfy(\.renderAll), let last = resolved.last,
               let copy = last.copy, let grid = grids[last.segment.source], grid.hasReordering,
               copy.start == .zero, copy.end == grid.end, !grid.isVariableRate {
                try MixedMovieTiming.normalize(destination, copiedFrames: grid.count)
            }
            let written = AVURLAsset(url: destination)
            if container == .mov { try await BokkiCapture.verifyMovieMetadata(movieTags, in: written) }
            if options.copyOnly {
                try await verifyCopiedFormat(source: assets.asset(for: reference), written: written)
            }
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        }

        // Keep Finder's dates from the reference clip when it is a file.
        if let url = reference.url, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
            var copied: [FileAttributeKey: Any] = [:]
            if let created = attrs[.creationDate] { copied[.creationDate] = created }
            if let modified = attrs[.modificationDate] { copied[.modificationDate] = modified }
            try? FileManager.default.setAttributes(copied, ofItemAtPath: destination.path)
        }
        progress(1)
        return notes
    }

    /// The display size (rotation applied) of the reference clip of a plan: the picture size the export has without a canvas choice.
    public static func referenceDisplaySize(plan: EditPlan, provider: SourceAssetProvider = FileSourceProvider()) async throws -> CGSize? {
        try await referencePicture(plan: plan, provider: provider)?.size
    }

    /// The sheet must describe the same footage the writer selected, even when the timeline starts with a map or photo.
    public static func referencePicture(plan: EditPlan, provider: SourceAssetProvider = FileSourceProvider()) async throws -> (source: SourceRef, size: CGSize)? {
        guard let join = try await Compatibility.analyse(plan.originalSources, weights: plan.sourceWeights, provider: provider) else { return nil }
        let asset = try await SourceAssets(provider: provider).asset(for: join.reference)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let rect = CGRect(origin: .zero, size: try await video.load(.naturalSize)).applying(try await video.load(.preferredTransform))
        return (join.reference, CGSize(width: abs(rect.width), height: abs(rect.height)))
    }

    /// The sources that must be re-encoded to the reference clip's format for this plan (empty unless `conformJoins`).
    public static func conformedSources(plan: EditPlan, options: ExportOptions, provider: SourceAssetProvider = FileSourceProvider()) async throws -> Set<SourceRef> {
        if options.output != nil { return Set(plan.sources) }
        guard options.conformJoins else { return Set(plan.sources.filter(\.isAdjusted)) }
        let issues = try await Compatibility.issues(for: plan.originalSources, weights: plan.sourceWeights, provider: provider)
        return conformedSources(plan: plan, options: options, issues: issues)
    }

    static func conformedSources(plan: EditPlan, options: ExportOptions, issues: [SourceIssues]) -> Set<SourceRef> {
        if options.output != nil { return Set(plan.sources) }
        let adjusted = Set(plan.sources.filter(\.isAdjusted))
        guard options.conformJoins, issues.allSatisfy(\.isConformable) else { return adjusted }
        return adjusted.union(issues.map(\.source))
    }

    /// Runs the export once. iOS 18 and later use the throwing `export(to:as:)`; the older completion-handler API is
    /// called exactly once through a continuation (the deprecated async wrapper can trap with "more than once").
    static func runExport(_ session: AVAssetExportSession, to url: URL, as type: AVFileType, progress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        if #available(iOS 18.0, macOS 15.0, *) {
            // Progress is polled, not read from the session's state sequence: building that sequence's first "exporting"
            // state reads the status twice and traps (SIGTRAP) when a short export finishes between the two reads
            // (BOKKI Encoder `546b1a4`, forced there on iOS 27.0/27.1 and macOS 26.6). `ExportProgressTests` keeps it out.
            let watcher = Task.detached {
                while !Task.isCancelled { progress(Double(session.progress)); try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            defer { watcher.cancel() }
            try await withTaskCancellationHandler {
                try await session.export(to: url, as: type)
            } onCancel: {
                session.cancelExport()
            }
        } else {
            session.outputURL = url
            session.outputFileType = type
            let poller = Task.detached {
                while !Task.isCancelled { progress(Double(session.progress)); try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            defer { poller.cancel() }
            await withTaskCancellationHandler {
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in session.exportAsynchronously { done.resume() } }
            } onCancel: {
                session.cancelExport()
            }
            if session.status == .cancelled { throw CancellationError() }
            guard session.status == .completed else { throw session.error ?? CoreError(tr("Export failed.", "내보내기에 실패했습니다.")) }
        }
    }

    /// Rough size of the output: each segment's share of its source file. Unknown (0) for sources without a file.
    public static func estimatedOutputBytes(plan: EditPlan, sourceDurations: [SourceRef: CMTime] = [:]) -> Int64 {
        var total = 0.0
        for s in plan.segments {
            guard let url = s.source.url,
                  let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  let duration = sourceDurations[s.source], duration.seconds > 0 else { continue }
            total += Double(size) * s.duration.seconds / duration.seconds
        }
        return Int64(total)
    }

    private static func verifyCopiedFormat(source: AVAsset, written: AVAsset) async throws {
        let original = try await FormatSignature.read(source)
        let output = try await FormatSignature.read(written)
        guard original.matchesCopiedPicture(output), original.audio == output.audio else {
            throw CoreError(tr("The saved format, rotation, color or audio differs from the source. Nothing was saved.",
                               "영상 형식, 회전, 색상 또는 소리 구성이 달라져 저장하지 않았어요."))
        }
    }

    /// Do not send renamed MP4s or unknown brands through the kit's track writer here.
    private static func isLocalQuickTime(_ url: URL) -> Bool {
        guard url.isFileURL, let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 12), header.count == 12 else { return false }
        return header.dropFirst(4).elementsEqual("ftypqt  ".utf8)
    }

    /// The bytes an export writes: the finished file, and the intermediate files that sit beside it until it is written.
    struct SpaceNeed: Equatable {
        var output: Double
        var scratch: Double
        var total: Double { output + scratch }
    }

    /// A source's data rates in bytes a second (picture, sound), from its tracks; for a track that reports none, the file's
    /// size over its length. Works for sources without a file (a Photos asset) too.
    struct DataRates: Equatable {
        var video: Double
        var audio: Double
    }

    static func dataRates(_ asset: AVAsset, url: URL?) async throws -> DataRates {
        var video = 0.0, audio = 0.0
        for track in try await asset.loadTracks(withMediaType: .video) { video += Double(try await track.load(.estimatedDataRate)) / 8 }
        for track in try await asset.loadTracks(withMediaType: .audio) { audio += Double(try await track.load(.estimatedDataRate)) / 8 }
        if video <= 0, let url, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            let seconds = try await asset.load(.duration).seconds
            if seconds > 0 { video = max(Double(size) / seconds - audio, 0) }
        }
        return DataRates(video: video, audio: audio)
    }

    /// What an export of `resolved` will write. A copied stretch takes its share of its source; a re-encoded one is written at
    /// the re-encoder's bitrate (the source's picture rate, at least 8 Mbit/s, times the first rung of the ladder) and exists
    /// twice while the export runs (the intermediate file and its copy in the result); a sound-only render adds its sound.
    /// The old check asked for the whole size of every source, which refused a short cut of a long video on a nearly full
    /// phone and let a long re-encode (a speed change, a canvas) start without room for it.
    static func spaceNeeded(_ resolved: [ResolvedSegment], rates: [SourceRef: DataRates]) -> SpaceNeed {
        var need = SpaceNeed(output: 0, scratch: 0)
        for item in resolved {
            guard let r = rates[item.segment.source] else { continue }
            let copied = r.video + r.audio
            let encoded = max(r.video, 1_000_000) * Reencoder.bitrateLadder[0] + r.audio
            if item.renderAll {
                let bytes = encoded * item.segment.duration.seconds
                need.output += bytes; need.scratch += bytes
                continue
            }
            for part in [item.head, item.tail].compactMap({ $0 }) {
                let bytes = encoded * part.duration.seconds
                need.output += bytes; need.scratch += bytes
            }
            if let copy = item.copy { need.output += copied * copy.duration.seconds }
            if item.renderAudio { need.scratch += r.audio * item.segment.duration.seconds }
        }
        return need
    }

    static func spaceNeeded(_ resolved: [ResolvedSegment], assets: SourceAssets) async throws -> SpaceNeed {
        var rates: [SourceRef: DataRates] = [:]
        for source in Set(resolved.map(\.segment.source)) {
            rates[source] = try await dataRates(try await assets.asset(for: source), url: source.url)
        }
        return spaceNeeded(resolved, rates: rates)
    }

    /// Refuses to start when the destination volume clearly cannot hold what the export writes (10 % and 20 MB to spare).
    static func checkFreeSpace(need: SpaceNeed, destination: URL) throws {
        let directory = destination.deletingLastPathComponent()
        let important = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        guard let free = availableSpace(important: important, capacity: try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) else { return }
        try checkFreeSpace(need: need, free: free)
    }

    // Some external volumes report zero for the purgeable-space estimate even
    // when space is free. Only fall back to the same volume's ordinary capacity.
    static func availableSpace(important: Int64?, capacity: @autoclosure () -> Int?) -> Int64? {
        if let important, important > 0 { return important }
        if let bytes = capacity(), bytes >= 0 { return Int64(bytes) }
        return important
    }

    static func checkFreeSpace(need: SpaceNeed, free: Int64) throws {
        let wanted = need.total * 1.1 + 20_000_000
        guard need.total > 0, Double(free) < wanted else { return }
        let needed = ByteCountFormatter.string(fromByteCount: Int64(wanted), countStyle: .file)
        let have = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        throw CoreError(tr("Not enough free storage to export (about \(needed) needed, \(have) available).", "내보낼 저장 공간이 부족합니다 (약 \(needed) 필요, \(have) 남음)."))
    }

    /// Every picture this export re-encodes gets an encoder before the first render starts: a source whose codec can't be
    /// re-encoded (or a ProRes clip on a device without a ProRes encoder) fails here with a clear message, instead of after
    /// minutes of rendering, or as a failed fallback round.
    static func requireReencodable(_ resolved: [ResolvedSegment], assets: SourceAssets, target: ConformTarget?) async throws {
        var checked = Set<SourceRef>()
        for item in resolved where (item.renderAll || item.head != nil || item.tail != nil) && !checked.contains(item.segment.source) {
            checked.insert(item.segment.source)
            let asset = try await assets.asset(for: item.segment.source)
            guard let video = try await asset.loadTracks(withMediaType: .video).first, let format = try await video.load(.formatDescriptions).first else { continue }
            do {
                if item.conform, let target {
                    _ = try await VideoEncoderConfig.make(for: target.video, format: target.format, bitrateScale: Reencoder.bitrateLadder[0], output: target.output)
                } else {
                    _ = try await VideoEncoderConfig.make(for: video, format: format, bitrateScale: Reencoder.bitrateLadder[0])
                }
            } catch let error as CoreError {
                throw CoreError("\(item.segment.source.displayName): " + error.message)
            }
        }
    }

    static func loadGrids(_ plan: EditPlan, assets: SourceAssets, known: [SourceRef: FrameGrid]? = nil) async throws -> [SourceRef: FrameGrid] {
        var grids = known ?? [:]
        for source in plan.sources where grids[source] == nil {
            grids[source] = try await assets.frameGrid(for: source)
        }
        return grids
    }

    /// Every cut-in/out must sit exactly on a video frame boundary (use `FrameGrid` to place cuts).
    static func requireFrameAligned(_ plan: EditPlan, grids: [SourceRef: FrameGrid]) throws {
        for s in plan.segments {
            let grid = grids[s.source]!
            let startOK = CMTimeCompare(s.start.cmTime, .zero) == 0 || grid.containsFrame(at: s.start.cmTime)
            let endOK = CMTimeCompare(s.end.cmTime, grid.end) >= 0 || grid.containsFrame(at: s.end.cmTime)
            if !startOK || !endOK {
                throw CoreError(tr("A cut isn't on a frame boundary (\(s.source.displayName)). Snap it with FrameGrid and try again.", "컷 위치가 프레임 경계가 아닙니다 (\(s.source.displayName)). FrameGrid로 위치를 맞춘 뒤 다시 시도하세요."))
            }
        }
    }

    /// Timing trace for diagnosing slow exports (set by the app's `-export` harness; nil otherwise).
    nonisolated(unsafe) public static var perfTrace: (@Sendable (String) -> Void)?
    static func perf(_ message: @autoclosure () -> String) { perfTrace?(message()) }

    /// Renders a whole retimed (or forced) segment with a quality check; one retry at a higher bitrate, then fail.
    /// A cut rendered whole: its picture file(s) in order with the output length each covers (several for a long sped-up cut
    /// rendered in pieces), a separate sound file when the pieces have none, the frame count, the measured quality and — for a
    /// long sped-up cut — the reference frames captured during the render, which the verifier compares the finished file against.
    struct Rendered {
        // the assets are kept here for the whole export: a composition only references a track, and an asset that is
        // released before the final write makes that write fail
        var pieces: [(url: URL, duration: CMTime, asset: AVURLAsset)]
        var audio: (url: URL, asset: AVURLAsset)?
        var info: Renderer.Info
        var stats: QualityVerifier.Stats
        var references: [QualityVerifier.Reference]
    }

    /// - Parameter references: how many reference grids a sped-up cut keeps and their pixel stride (see `QualityVerifier.referencePlan`).
    static func renderFull(source: AVAsset, segment: CutSegment, conform: ConformTarget? = nil, grid: FrameGrid? = nil,
                           references plan: (samples: Int, stride: Int)? = nil) async throws -> Rendered {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-segment-\(UUID().uuidString).mov")
        var last: QualityVerifier.Stats?
        // A long sped-up cut is compared on reference frames taken while the render decodes them (the frames it keeps are
        // known in advance: every speed-th one), so the source is never decoded a second time and no clock has to be matched.
        let sourceFrames = grid?.frameTimes(in: segment.range).count ?? 0
        // every sped-up cut: a camera file's frames at the edges of a cut are not always the same set when read through the
        // composition the render uses and the plain reader the comparison used, which made the frame counts disagree
        let useReferences = conform == nil && segment.speed > 1 && sourceFrames > 0
        let wanted = Set(useReferences ? QualityVerifier.sampleIndices(count: Renderer.keptCount(sourceFrames, speed: segment.speed), maxSamples: plan?.samples ?? 48) : [])
        let fixedStride = plan?.stride
        // A fast cut (4× and up) packs far more change into each frame, and on real footage the first rung missed the floor
        // (16×: SSIM 0.972 / worst 0.935 at 2×, 0.982 / 0.965 at 3×) — a wasted minute of decoding. It starts one rung up.
        let ladder = (segment.speed >= 4 ? Array(Reencoder.bitrateLadder.dropFirst()) : Reencoder.bitrateLadder) + [4.5]
        // the files of the attempt in progress: a render or quality check that throws (or is cancelled) leaves none behind
        var attempt: [URL] = []
        do {
        for scale in ladder {   // sharp text on a screen recording can need more than a camera clip
            let t0 = Date()
            let references = ReferenceBox()
            var capture: (@Sendable (Int, CVPixelBuffer) -> Void)?
            if useReferences {
                capture = { (index: Int, pixels: CVPixelBuffer) in
                    guard wanted.contains(index) else { return }
                    let stride = fixedStride ?? QualityVerifier.gridStride(width: CVPixelBufferGetWidthOfPlane(pixels, 0))
                    references.add(QualityVerifier.Reference(index: index, grid: QualityVerifier.lumaGrid(pixels, stride: stride)))
                }
            }
            var result: Rendered
            if let grid, Renderer.rendersInPieces(segment, conform: conform, sourceFrames: sourceFrames) {
                let pieces = try await Renderer.renderSegmentInPieces(asset: source, segment: segment, grid: grid, bitrateScale: scale, captureVideo: capture)
                result = Rendered(pieces: pieces.video.map { ($0.url, $0.duration, AVURLAsset(url: $0.url)) }, audio: pieces.audio.map { ($0, AVURLAsset(url: $0)) },
                                  info: pieces.info, stats: QualityVerifier.Stats(frames: pieces.info.frames, averagePSNR: .nan, minimumPSNR: .nan), references: [])
            } else {
                let info = try await Renderer.renderSegment(asset: source, segment: segment, to: url, bitrateScale: scale, conform: conform, captureVideo: capture)
                result = Rendered(pieces: [(url, segment.duration, AVURLAsset(url: url))], audio: nil, info: info, stats: QualityVerifier.Stats(frames: info.frames, averagePSNR: .nan, minimumPSNR: .nan), references: [])
            }
            attempt = result.pieces.map(\.url) + (result.audio.map { [$0.url] } ?? [])
            let info = result.info
            perf(String(format: "renderFull encode scale %.1f speed %.0fx src %.1fs out %.1fs conform %@ pieces %d: %.1f s", scale, segment.speed, segment.range.duration.seconds, segment.duration.seconds, conform != nil ? "yes" : "no", result.pieces.count, Date().timeIntervalSince(t0)))
            // A conformed picture has another size and frame rate, so it cannot be compared pixel by pixel; its frame
            // times and length are checked by the verifier instead.
            if conform != nil { return result }
            let t1 = Date()
            if useReferences { perf("quality check: grid frames \(sourceFrames), kept \(Renderer.keptCount(sourceFrames, speed: segment.speed)), written \(info.frames), references \(references.values.count)") }
            let outputs = result.pieces.map { (asset: $0.asset as AVAsset, range: CMTimeRange(start: .zero, duration: $0.duration)) }
            let stats = useReferences
                ? try await QualityVerifier.compare(references: references.values, outputs: outputs)
                : try await QualityVerifier.psnr(source: source, sourceRange: segment.range, output: outputs[0].asset, outputRange: outputs[0].range, speed: segment.speed)
            last = stats
            perf(String(format: "renderFull ssim %.4f (min %.4f) psnr %.1f dB (min %.1f) passes %@: %.1f s", stats.averageSSIM, stats.minimumSSIM, stats.averagePSNR, stats.minimumPSNR, QualityVerifier.passes(stats) ? "yes" : "NO", Date().timeIntervalSince(t1)))
            if QualityVerifier.passes(stats) { result.stats = stats; result.references = references.values; return result }
            Reencoder.frameUntick?(info.frames)   // the retry writes the same frames again: the progress bar must not run past them
            for piece in result.pieces { try? FileManager.default.removeItem(at: piece.url) }
            if let audio = result.audio { try? FileManager.default.removeItem(at: audio.url) }
            attempt = []
        }
        } catch {
            for file in attempt + [url] { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        try? FileManager.default.removeItem(at: url)
        throw CoreError(String(format: tr("A re-encoded cut didn't reach the quality floor (SSIM %.4f, minimum %.4f; PSNR %.1f dB), so nothing was exported.", "재인코딩한 컷의 화질이 기준에 못 미쳐(SSIM %.4f, 최저 %.4f, PSNR %.1f dB) 내보내지 않았습니다."), last?.averageSSIM ?? 0, last?.minimumSSIM ?? 0, last?.averagePSNR ?? 0))
    }

    /// Renders one head, checking its quality against the source; one retry at a higher bitrate, then fail.
    /// A privacy-cut head could not be re-encoded at the required quality. `exportAdaptive` handles this by
    /// copying that cut with its hidden lead-in frames and saying so.
    public struct PrivacyHeadError: Error, LocalizedError {
        public var segment: Int
        public var detail: String
        public var errorDescription: String? { detail }
    }

    /// Like `export`, but when a privacy-cut head misses the quality floor, retries with that cut copied as is
    /// (its lead-in frames stay hidden in the file). Returns the notes and the options actually used: pass the
    /// same options to `CutVerifier.verify`.
    public static func exportAdaptive(
        plan: EditPlan,
        destination: URL,
        container: OutputContainer = .mov,
        options: ExportOptions = ExportOptions(),
        provider: SourceAssetProvider = FileSourceProvider(),
        progress: @escaping @Sendable (Double) -> Void,
        references: ReferenceStore? = nil
    ) async throws -> (notes: [String], options: ExportOptions) {
        var used = options
        var extra: [String] = []
        for _ in 0...plan.segments.count {
            do {
                references?.clear()
                let notes = try await export(plan: plan, destination: destination, container: container, options: used, provider: provider, progress: progress,
                                             onRenderedReference: { references?.set($0, $1) })
                return (notes + extra, used)
            } catch let error as PrivacyHeadError {
                try? FileManager.default.removeItem(at: destination)
                if used.copyOnly { throw error }
                if used.requireCleanCuts {
                    guard used.forceRender.insert(error.segment).inserted else { throw error }
                    continue
                }
                used.skipPrivacy.insert(error.segment)
                extra.append(tr("The start of cut \(error.segment + 1) couldn't be re-encoded at the original quality, so it was copied as is; footage just before it may stay hidden in the file.", "컷 \(error.segment + 1)의 시작 부분을 원본 화질로 재인코딩하지 못해 그대로 복사했습니다. 컷 바로 앞 장면이 파일에 숨은 채 남을 수 있습니다."))
            }
        }
        throw CoreError(tr("Export failed.", "내보내기에 실패했습니다."))
    }

    /// Exports, verifies, and when the verification finds a problem re-exports with only the cuts that failed rendered
    /// (re-encoded) instead of copied; the cuts that verified stay exact copies. Problems that belong to no single cut
    /// render every cut. It stops when nothing is left to render: the returned report then says what is still wrong.
    /// - Parameter onRound: called with the round number (0 for the first export) when an export starts.
    public static func exportVerified(
        plan: EditPlan,
        destination: URL,
        container: OutputContainer = .mov,
        options: ExportOptions = ExportOptions(),
        provider: SourceAssetProvider = FileSourceProvider(),
        onRound: @escaping @Sendable (Int) -> Void = { _ in },
        progress: @escaping @Sendable (Double) -> Void,
        verifyProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (notes: [String], report: VerifyReport, options: ExportOptions) {
        var used = options
        var rendered: [Int] = []             // cuts re-encoded because their copy failed verification, in the order found
        let renderable = Set(plan.segments.indices.filter { !plan.segments[$0].prerendered })
        var round = 0
        // The previous round's file and what was known about it, kept aside while the next round re-encodes: when that round
        // fails (a cut that can't be re-encoded, such as ProRes, or a render error) the user still gets the earlier file and
        // its report, instead of nothing. Before, the earlier file was deleted before the next round started.
        var previous: (file: URL, notes: [String], report: VerifyReport, options: ExportOptions)?
        defer { if let previous { try? FileManager.default.removeItem(at: previous.file) } }
        while true {
            onRound(round)
            let tRound = Date()
            perf("round \(round) start (forceRender \(used.forceRender.sorted()))")
            let references = ReferenceStore()
            let notes: [String], usedOptions: ExportOptions, report: VerifyReport
            do {
                (notes, usedOptions) = try await exportAdaptive(plan: plan, destination: destination, container: container, options: used, provider: provider, progress: progress, references: references)
                perf(String(format: "round %d export done: %.1f s", round, Date().timeIntervalSince(tRound)))
                let tVerify = Date()
                report = try await CutVerifier.verify(plan: plan, output: destination, options: usedOptions, provider: provider, references: references.values, progress: verifyProgress)
                perf(String(format: "round %d verify %@: %.1f s, failed segments %@", round, report.ok ? "ok" : "FAILED", Date().timeIntervalSince(tVerify), report.failedSegments.sorted().description))
            } catch {
                // a cancelled export keeps nothing; any other failure of a later round gives back the round before it
                guard !(error is CancellationError), !Task.isCancelled, let kept = previous else { throw error }
                perf("round \(round) failed (\(error.localizedDescription)); keeping round \(round - 1)")
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: kept.file, to: destination)
                previous = nil
                var extra = kept.notes
                extra.append(tr("Re-encoding the cuts that failed the check didn't work (\(error.localizedDescription)), so the earlier result is kept; the report below lists what is still different.",
                                "확인에 실패한 컷을 재인코딩하지 못해(\(error.localizedDescription)) 앞서 만든 결과를 그대로 둡니다. 아래 보고서에 아직 다른 점이 있습니다."))
                return (extra, kept.report, kept.options)
            }
            var extra = notes
            if !rendered.isEmpty {
                extra.append(tr("\(rendered.count) cut(s) couldn't be copied exactly, so they were re-encoded; the others are exact copies.",
                                "정확히 복사할 수 없는 컷 \(rendered.count)개는 재인코딩했고, 나머지는 그대로 복사했습니다."))
            }
            if report.ok { return (extra, report, usedOptions) }
            if options.copyOnly { throw CoreError(tr("Copy verification failed. Nothing was saved.", "원본 복사 검증에 실패해 저장하지 않았습니다.")) }
            // what to render next: the cuts that failed and are not rendered yet; else every cut; else give up
            let failed = report.failedSegments.intersection(renderable).subtracting(usedOptions.forceRender)
            var next = usedOptions
            if !report.hasUnattributedFailure, !failed.isEmpty {
                next.forceRender.formUnion(failed)
                rendered.append(contentsOf: failed.sorted())
            } else if !usedOptions.forceRender.isSuperset(of: renderable) {
                next.forceRender = renderable
                rendered = renderable.sorted()
            } else {
                return (extra, report, usedOptions)
            }
            // this round's file goes aside (same folder, so it is a rename) until the next round has done better or failed
            if let old = previous { try? FileManager.default.removeItem(at: old.file) }
            let aside = destination.deletingLastPathComponent().appendingPathComponent(".bokki-previous-\(UUID().uuidString).\(destination.pathExtension)")
            try FileManager.default.moveItem(at: destination, to: aside)
            previous = (aside, extra, report, usedOptions)
            used = next
            round += 1
        }
    }

    /// Re-encodes a head in pieces of a few seconds (memory stays small for long slow-motion stretches). The pieces are
    /// returned in order and placed one after another by the exporter.
    /// - Parameter sliver: a remainder shorter than this is rounding, not footage (a tail of one frame is shorter than the 50 ms a head allows).
    static func renderHead(source: AVAsset, head: CMTimeRange, gridRate: Double? = nil, sliver: Double = 0.05) async throws -> ([(url: URL, duration: CMTime)], QualityVerifier.Stats, Double) {
        let piece = 4.0
        var urls: [(url: URL, duration: CMTime)] = [], frames = 0, psnrSum = 0.0, worst = Double.infinity, scale = 0.0
        var start = head.start
        while CMTimeCompare(start, head.end) < 0 {
            let remaining = CMTimeSubtract(head.end, start).seconds
            if gridRate == nil && remaining < sliver { break }   // rounding sliver: nothing left to re-encode
            // never leave a sliver at the end: a last piece under 2 s is joined into this one (the quality check needs frames)
            var length = remaining <= piece * 1.5 || remaining - piece < 2.0 ? remaining : piece
            var gridFrames: Int? = nil
            if let gridRate {
                // on the frame grid: whole frames per piece, so the pieces add up to exactly the grid's frame count
                // at least one frame: a head shorter than one grid frame (a few 240 fps frames regridded at 30) would
                // otherwise render nothing and leave black in the film
                let total = max(1, Int((head.duration.seconds * gridRate + 1e-6).rounded(.down)))
                let done = Int(((CMTimeSubtract(start, head.start)).seconds * gridRate + 1e-6).rounded())
                let left = total - done
                if left <= 0 { break }
                // the same tail rule as above, in frames: the last piece takes every frame left (a tail of a few frames is never dropped)
                let frames = remaining <= piece * 1.5 || remaining - piece < 2.0 ? left : min(Int((piece * gridRate).rounded()), left)
                debugLog("grid piece: rate \(gridRate) total \(total) done \(done) frames \(frames)")
                gridFrames = frames
                // whole frames, except the last piece, which runs to the end of the head (the last frame is held a little longer)
                length = frames == left ? remaining : Double(frames) / gridRate
            }
            let part = CMTimeRange(start: start, duration: CMTime(seconds: length, preferredTimescale: 90000))
            let (url, stats, s): (URL, QualityVerifier.Stats, Double)
            do { (url, stats, s) = try await renderHeadPiece(source: source, head: part, gridRate: gridRate, gridFrames: gridFrames) }
            catch { urls.forEach { try? FileManager.default.removeItem(at: $0.url) }; throw error }
            urls.append((url, part.duration))
            frames += stats.frames; psnrSum += stats.averagePSNR * Double(stats.frames); worst = min(worst, stats.minimumPSNR)
            scale = max(scale, s)
            start = CMTimeAdd(start, part.duration)
        }
        let average = frames > 0 ? psnrSum / Double(frames) : 0
        return (urls, QualityVerifier.Stats(frames: frames, averagePSNR: average, minimumPSNR: worst), scale)
    }

    static func renderHeadPiece(source: AVAsset, head: CMTimeRange, gridRate: Double? = nil, gridFrames: Int? = nil) async throws -> (URL, QualityVerifier.Stats, Double) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-head-\(UUID().uuidString).mov")
        if let gridRate {
            // on the frame grid the picture is the source's own picture at each grid time: the cut's verifier checks the
            // frame count and the grid times, so the piece is not compared frame by frame here
            let frames: Int
            do { frames = try await Reencoder.renderOnGrid(asset: source, range: head, to: url, bitrateScale: Reencoder.bitrateLadder[0], frameRate: gridRate, frameCount: gridFrames) }
            catch { try? FileManager.default.removeItem(at: url); throw error }
            return (url, QualityVerifier.Stats(frames: frames, averagePSNR: .nan, minimumPSNR: .nan), Reencoder.bitrateLadder[0])
        }
        var last: QualityVerifier.Stats?
        for scale in Reencoder.bitrateLadder {
            let stats: QualityVerifier.Stats
            do {
                try await Reencoder.render(asset: source, range: head, to: url, bitrateScale: scale)
                stats = try await QualityVerifier.psnr(source: source, sourceRange: head,
                                                       output: AVURLAsset(url: url), outputRange: CMTimeRange(start: .zero, duration: head.duration))
            } catch { try? FileManager.default.removeItem(at: url); throw error }
            last = stats
            if QualityVerifier.passes(stats) { return (url, stats, scale) }
        }
        try? FileManager.default.removeItem(at: url)
        throw CoreError(String(format: tr("The re-encoded start of a cut didn't reach the quality floor (PSNR %.1f dB, minimum %.1f dB), so nothing was exported.", "컷 시작 부분의 재인코딩 화질이 기준에 못 미쳐(PSNR %.1f dB, 최저 %.1f dB) 내보내지 않았습니다."), last?.averagePSNR ?? 0, last?.minimumPSNR ?? 0))
    }
}

extension EditPlan {
    /// Moves every cut to the nearest video-frame boundary of its source.
    public func snappedToFrames(provider: SourceAssetProvider = FileSourceProvider()) async throws -> EditPlan {
        let assets = SourceAssets(provider: provider)
        var grids: [SourceRef: FrameGrid] = [:]
        for source in sources { grids[source] = try await assets.frameGrid(for: source) }
        return EditPlan(segments: segments.map { s in
            guard !s.filler else { return s }                      // an empty stretch has no frames to snap to
            let g = grids[s.source]!
            let start = CMTimeCompare(s.start.cmTime, .zero) == 0 ? CMTime.zero : g.nearest(s.start.cmTime)
            let end = CMTimeCompare(s.end.cmTime, g.end) >= 0 ? g.end : g.nearest(s.end.cmTime)
            var snapped = CutSegment(source: s.source, start: RationalTime(start), end: RationalTime(end), speed: s.speed, volume: s.volume, transitionOut: s.transitionOut, prerendered: s.prerendered, fadeIn: s.fadeIn, fadeOut: s.fadeOut, filler: s.filler)
            snapped.transitionStyle = s.transitionStyle
            return snapped
        }, overlays: overlays, audio: audio, subtitles: subtitles, subtitleStyle: subtitleStyle)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}


/// Reference frames one render captured (a spread of the kept source pictures of a long sped-up cut), collected across queues.
final class ReferenceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [QualityVerifier.Reference] = []
    func add(_ reference: QualityVerifier.Reference) { lock.lock(); items.append(reference); lock.unlock() }
    var values: [QualityVerifier.Reference] { lock.lock(); defer { lock.unlock() }; return items }
}

/// The reference frames of every cut an export rendered whole, by segment index: the verifier compares the finished file against them.
public final class ReferenceStore: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int: [QualityVerifier.Reference]] = [:]
    public init() {}
    func set(_ index: Int, _ references: [QualityVerifier.Reference]) { lock.lock(); items[index] = references; lock.unlock() }
    func clear() { lock.lock(); items = [:]; lock.unlock() }
    public var values: [Int: [QualityVerifier.Reference]] { lock.lock(); defer { lock.unlock() }; return items }
}

/// Turns frame ticks from the renders into export progress (0 ... 0.9), at most a few updates a second.
final class ProgressMeter: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int
    private let report: @Sendable (Double) -> Void
    private var done = 0, last = Date.distantPast
    init(total: Int, report: @escaping @Sendable (Double) -> Void) { self.total = total; self.report = report }
    /// Frames a failed render attempt wrote: they will be written again by the retry.
    func untick(_ frames: Int) { lock.lock(); done = max(done - frames, 0); lock.unlock() }
    func tick() {
        lock.lock()
        done += 1
        let now = Date(), due = now.timeIntervalSince(last) > 0.2
        if due { last = now }
        let fraction = total > 0 ? min(Double(done) / Double(total), 1) : 0
        lock.unlock()
        if due { report(0.9 * fraction) }
    }
}
