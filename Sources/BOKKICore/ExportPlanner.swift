import AVFoundation

public struct ExportOptions: Sendable, Equatable {
    /// Re-encode the first GOP of every cut that starts between keyframes, so the footage the user deleted
    /// before the cut is not left in the file as hidden lead-in frames. Everything after the next keyframe is copied.
    public var privacyCut: Bool
    /// Never encode an intermediate or silently retry with a different output path.
    public var copyOnly = false
    /// Application exports must not retain unavailable pre-roll as hidden frames.
    public var requireCleanCuts = false
    /// Segments (by index in the plan) that must be rendered even though they could be copied. Used as the
    /// fallback after a lossless copy failed verification.
    public var forceRender: Set<Int>
    /// Segments whose privacy-cut head could not be re-encoded at the required quality (see `exportAdaptive`):
    /// they are copied with their hidden lead-in frames instead, and reported.
    public var skipPrivacy: Set<Int>
    /// Allow joining clips whose size, frame rate, codec settings or rotation differ: every clip that differs from
    /// the reference clip (the format with the most kept footage) is re-encoded to that clip's format (scaled to fit, frame rate converted, sound resampled).
    /// Without this such joins are refused (the app always sets it).
    public var conformJoins: Bool
    /// Seconds of sound fade out / in at every cut that jumps (the footage on either side is not continuous), so the join
    /// does not click. 0 keeps the sound of such cuts an exact copy. The editor builds the plan with it (`editPlanWithMap`).
    public var joinFade: Double
    /// Canvas shape / size / quality chosen for the export. When set, every cut is re-encoded into that frame.
    public var output: OutputSpec?

    public init(privacyCut: Bool = true, forceRender: Set<Int> = [], skipPrivacy: Set<Int> = [], conformJoins: Bool = false, joinFade: Double = 0, output: OutputSpec? = nil) {
        self.joinFade = joinFade
        self.output = output
        self.privacyCut = privacyCut
        self.forceRender = forceRender
        self.skipPrivacy = skipPrivacy
        self.conformJoins = conformJoins
    }
}

/// One plan segment split into the part that is re-encoded and the part that is copied byte for byte.
struct ResolvedSegment {
    var segment: CutSegment
    /// [start, next keyframe) in source time; nil when the cut starts on a keyframe (or privacy cut is off).
    var head: CMTimeRange?
    /// The copied remainder (the whole segment when there is no head); nil when the whole segment is re-encoded.
    var copy: CMTimeRange?
    /// The cut starts between keyframes of a source that cannot be safely spliced (frame reordering), so the
    /// footage before the cut stays in the file as hidden lead-in frames. Reported, never silent.
    var privacyUnavailable = false
    /// The whole segment (picture and sound) is rendered: speed changes, and forced fallbacks.
    var renderAll = false
    /// The picture is copied as above but the sound is re-encoded (volume change or mute).
    var renderAudio = false
    var forcedFallback = false
    /// The clip differs from the reference clip of the join and is re-encoded to the reference clip's format.
    var conform = false
    /// [last clean end, cut end) in source time: the end of a cut that stops inside a B-frame reorder group, re-encoded so
    /// the copy before it keeps no later (deleted) frame. Nil for a copy that ends cleanly.
    var tail: CMTimeRange? = nil

    var headDuration: CMTime { head?.duration ?? .zero }
    var tailDuration: CMTime { tail?.duration ?? .zero }
}

enum ExportPlanner {
    static func resolve(plan: EditPlan, grids: [SourceRef: FrameGrid], options: ExportOptions, conform: Set<SourceRef> = []) -> [ResolvedSegment] {
        plan.segments.enumerated().map { index, segment in
            // A dissolve this engine rendered starts on a key frame and holds nothing deleted: a plain copy.
            if segment.prerendered || segment.filler { return ResolvedSegment(segment: segment, head: nil, copy: segment.range) }
            if conform.contains(segment.source) {
                return ResolvedSegment(segment: segment, head: nil, copy: nil, renderAll: true, conform: true)
            }
            // Retimed segments are rendered whole; a forced fallback renders a segment that could be copied.
            if segment.speed != 1 || options.forceRender.contains(index) {
                return ResolvedSegment(segment: segment, head: nil, copy: nil, renderAll: true, forcedFallback: segment.speed == 1)
            }
            var resolved = resolveCopy(segment, grids: grids, options: options, index: index)
            if options.requireCleanCuts && resolved.privacyUnavailable {
                // Keep preview and export in sync. Copy-only rejects renderAll before encoding starts.
                return ResolvedSegment(segment: segment, head: nil, copy: nil, renderAll: true, forcedFallback: true)
            }
            let sound = grids[segment.source]?.audioRange
            let hasSound = sound.map { let o = segment.range.intersection($0); return !o.isEmpty && o.duration.seconds > 0.001 } ?? false   // no sound track: nothing to change
            resolved.renderAudio = (segment.volume != 1 || segment.hasFade) && hasSound
            return resolved
        }
    }

    private static func resolveCopy(_ segment: CutSegment, grids: [SourceRef: FrameGrid], options: ExportOptions, index: Int) -> ResolvedSegment {
        let resolved = resolveCopyStart(segment, grids: grids, options: options, index: index)
        guard options.privacyCut, !resolved.privacyUnavailable, !options.skipPrivacy.contains(index), let grid = grids[segment.source] else { return resolved }
        return withCleanEnd(resolved, grid: grid)
    }

    /// A copy that ends inside a B-frame reorder group would keep the later frame that group refers to (hidden, but deleted
    /// footage): the copy stops at the last clean end before it and the rest of the cut is re-encoded as a tail. When no clean
    /// end is left in the copy, the whole cut is re-encoded.
    static func withCleanEnd(_ item: ResolvedSegment, grid: FrameGrid) -> ResolvedSegment {
        guard let copy = item.copy, !grid.isCleanEnd(copy.end) else { return item }
        var out = item
        if let stop = grid.cleanEnd(atOrBefore: copy.end, after: copy.start) {
            out.copy = CMTimeRange(start: copy.start, end: stop)
            out.tail = CMTimeRange(start: stop, end: copy.end)
        } else {
            out.head = item.segment.range
            out.copy = nil
        }
        return out
    }

    private static func resolveCopyStart(_ segment: CutSegment, grids: [SourceRef: FrameGrid], options: ExportOptions, index: Int) -> ResolvedSegment {
        do {
            let range = segment.range
            guard options.privacyCut, let grid = grids[segment.source] else { return ResolvedSegment(segment: segment, head: nil, copy: range) }
            let skipped = options.skipPrivacy.contains(index)

            // A copy may start where a key frame starts (or at the very beginning of the track): nothing earlier
            // has to be stored to decode it.
            // Variable-rate footage (slow motion): a copy that starts inside the clip brings earlier frames along, which
            // stay hidden in the file. Such a cut is re-encoded whole instead, so nothing deleted is left in it.
            if grid.isVariableRate, let first = grid.times.first, CMTimeCompare(range.start, first) > 0 {
                return ResolvedSegment(segment: segment, head: range, copy: nil)
            }
            let nextSync = grid.cleanSync(atOrAfter: range.start)
            // a copy starts exactly on a clean key frame, or at the very first frame of the track (nothing precedes it)
            let atTrackStart = grid.times.first.map { CMTimeCompare(range.start, $0) <= 0 } ?? true
            let startsOnKeyFrame = atTrackStart || nextSync == range.start
            if startsOnKeyFrame { return ResolvedSegment(segment: segment, head: nil, copy: range) }
            // B-frame sources take the same path: the head is re-encoded and the copy starts on a clean key frame (see
            // cleanSyncTimes). Only a cut with no clean key frame left to start from cannot be made private.
            if skipped || (grid.hasReordering && grid.cleanSyncTimes.isEmpty) { return ResolvedSegment(segment: segment, head: nil, copy: range, privacyUnavailable: true) }

            // The re-encoded head runs up to the first clean key frame, so an open GOP at the cut (its leading pictures)
            // is re-encoded with the head and the copy starts where nothing earlier is needed.
            if let next = nextSync, CMTimeCompare(next, range.end) < 0 {
                return ResolvedSegment(segment: segment,
                                       head: CMTimeRange(start: range.start, end: next),
                                       copy: CMTimeRange(start: next, end: range.end))
            }
            // The whole cut sits inside one GOP.
            return ResolvedSegment(segment: segment, head: range, copy: nil)
        }
    }
}

/// What an export will do, before it runs: how much is copied exactly and how much is re-encoded, and why.
public struct ExportPreview: Sendable {
    public enum Reason: String, Sendable { case privacyCut, speed, volume, fallback, join, dissolve, gap }

    public struct Item: Sendable {
        public var reason: Reason
        public var seconds: Double
        public var source: String
    }

    public var totalSeconds: Double
    /// Output seconds whose picture and sound are exact copies of the source.
    public var copiedSeconds: Double
    /// Output seconds whose picture is re-encoded.
    public var reencodedVideoSeconds: Double
    /// Output seconds whose sound is re-encoded.
    public var reencodedAudioSeconds: Double
    public var items: [Item]
    public var warnings: [String]

    public var reencodedFraction: Double { totalSeconds > 0 ? min(1, max(reencodedVideoSeconds, reencodedAudioSeconds) / totalSeconds) : 0 }
    public var isFullyLossless: Bool { items.isEmpty && warnings.isEmpty }
}

extension CutExporter {
    /// Dry run: reads the frame structure of the sources and reports what `export` would re-encode.
    /// What an export will do with a plan segment (the timeline shows it per cut).
    public enum SegmentKind: Sendable, Equatable {
        /// Copied as is: the lossless case.
        case exact
        /// Copied, with its start re-encoded (a cut that begins inside a group of pictures) for `seconds`.
        case partial(seconds: Double)
        /// The picture is copied, the sound is re-encoded (a volume change or mute).
        case sound
        /// Picture and sound are re-encoded (speed change, a clip brought to the join's format, a dissolve file).
        case render
    }

    /// The kind of every plan segment, in order. `grids` can be passed when the caller has them already (the editor
    /// keeps each clip's frame grid), so the sources are not read again for the frame times.
    public static func segmentKinds(
        plan: EditPlan,
        options: ExportOptions = ExportOptions(),
        provider: SourceAssetProvider = FileSourceProvider(),
        grids knownGrids: [SourceRef: FrameGrid]? = nil
    ) async throws -> [SegmentKind] {
        let assets = SourceAssets(provider: provider)
        let grids = try await loadGrids(plan, assets: assets, known: knownGrids)
        let conform = try await conformedSources(plan: plan, options: options, provider: provider)
        return ExportPlanner.resolve(plan: plan, grids: grids, options: options, conform: conform).map { item in
            if item.segment.prerendered || item.segment.filler || item.renderAll { return .render }
            if item.renderAudio { return .sound }
            if item.head != nil || item.tail != nil { return .partial(seconds: item.headDuration.seconds + item.tailDuration.seconds) }
            return .exact
        }
    }

    /// Reuse the editor's grids for estimates only. Newly rendered sources still need their own grid.
    public static func preview(
        plan: EditPlan,
        options: ExportOptions = ExportOptions(),
        provider: SourceAssetProvider = FileSourceProvider(),
        grids known: [SourceRef: FrameGrid]? = nil
    ) async throws -> ExportPreview {
        let assets = SourceAssets(provider: provider)
        let grids = try await loadGrids(plan, assets: assets, known: known)
        let conform = try await conformedSources(plan: plan, options: options, provider: provider)
        let resolved = ExportPlanner.resolve(plan: plan, grids: grids, options: options, conform: conform)
        var items: [ExportPreview.Item] = []
        var video = 0.0, audio = 0.0, copied = 0.0, warnings = Set<String>()
        for item in resolved {
            let name = item.segment.source.displayName
            let out = item.segment.duration.seconds
            if item.segment.prerendered || item.segment.filler {
                video += out; audio += out
                items.append(.init(reason: item.segment.filler ? .gap : .dissolve, seconds: out, source: name))
                continue
            }
            if item.renderAll {
                video += out; audio += out
                items.append(.init(reason: item.conform ? .join : (item.forcedFallback ? .fallback : .speed), seconds: out, source: name))
            } else {
                if item.head != nil || item.tail != nil {
                    let seconds = item.headDuration.seconds + item.tailDuration.seconds
                    video += seconds
                    items.append(.init(reason: .privacyCut, seconds: seconds, source: name))
                }
                if item.renderAudio {
                    audio += out
                    items.append(.init(reason: .volume, seconds: out, source: name))
                }
                if item.copy != nil, !item.renderAudio { copied += item.copy!.duration.seconds }
                if item.privacyUnavailable {
                    warnings.insert(tr("Privacy cut isn't available for \(name); footage just before a cut may stay hidden in the file.", "\(name)에는 프라이버시 컷을 적용할 수 없어 컷 바로 앞 장면이 파일에 숨은 채 남을 수 있습니다."))
                }
            }
            if item.renderAll || item.renderAudio {
                let asset = try await assets.asset(for: item.segment.source)
                if try await asset.loadTracks(withMediaType: .audio).count > 1, item.renderAudio || item.segment.speed != 1 || item.segment.volume != 1 || item.conform {
                    warnings.insert(tr("Extra audio tracks (such as spatial audio) are silenced in cuts whose speed, volume or format changed.", "속도·볼륨·형식을 바꾼 컷에서는 추가 오디오 트랙(공간 오디오 등)이 무음 처리됩니다."))
                }
            }
        }
        return ExportPreview(totalSeconds: plan.totalDuration.seconds, copiedSeconds: copied, reencodedVideoSeconds: video, reencodedAudioSeconds: audio,
                             items: items, warnings: warnings.sorted())
    }
}

extension CutExporter {
    /// Dry-run the same strict check used immediately before writing. A nil result still requires output verification.
    public static func copyObstacle(plan: EditPlan, options: ExportOptions,
                                    provider: SourceAssetProvider = FileSourceProvider(),
                                    grids known: [SourceRef: FrameGrid]? = nil) async throws -> String? {
        guard !plan.segments.isEmpty else { return tr("No cuts left to save.", "저장할 장면이 없어요.") }
        let issues = try await Compatibility.issues(for: plan.originalSources, weights: plan.sourceWeights, provider: provider)
        let assets = SourceAssets(provider: provider)
        let grids = try await loadGrids(plan, assets: assets, known: known)
        if !plan.segments.contains(where: \.filler) { try requireFrameAligned(plan, grids: grids) }
        let resolved = ExportPlanner.resolve(plan: plan, grids: grids, options: options)
        return copyObstacle(plan: plan, options: options, resolved: resolved, issues: issues)
    }

    static func copyObstacle(plan: EditPlan, options: ExportOptions, resolved: [ResolvedSegment], issues: [SourceIssues]) -> String? {
        if plan.cameraPictureRendered && !plan.segments.contains(where: { $0.look != nil }) {
            return tr("This edit already contains rendered frames.", "이미 새로 만든 화면이 포함돼 무인코딩으로 저장할 수 없어요.")
        }
        guard options.privacyCut else { return tr("Clean cuts are required.", "삭제한 장면을 제외하는 검사가 필요해요.") }
        if options.output != nil { return tr("Changing the output format requires encoding.", "출력 설정을 바꾸면 영상을 다시 만들어요.") }
        if !plan.overlays.isEmpty { return tr("Layers change the picture.", "겹쳐 놓은 장면을 합쳐야 해요.") }
        if !plan.audio.isEmpty { return tr("Added sound needs mixing.", "추가한 소리를 섞어야 해요.") }
        if resolved.contains(where: { $0.segment.source.id.hasPrefix(ClipRef.imagePrefix) }) {
            return tr("Photos and maps become video scenes.", "사진과 지도는 영상으로 만들어 넣어요.")
        }
        if let mismatch = issues.first, let issue = mismatch.issues.first {
            let n = (plan.segments.firstIndex { $0.source == mismatch.source } ?? 0) + 1
            return tr("Scene \(n) needs conversion. ", "\(n)번째 장면을 변환해야 해요. ") + issue.message
        }
        for (i, item) in resolved.enumerated() {
            let s = item.segment
            if s.filler || s.prerendered || (s.transitionOut ?? 0) != 0 {
                return tr("Gaps and transitions need new frames.", "빈 구간과 전환 효과에는 새 화면이 필요해요.")
            }
            if s.source.isAdjusted || s.speed != 1 || s.look != nil || s.timelapse != nil {
                return tr("Scene \(i + 1) has picture or speed changes.", "\(i + 1)번째 장면의 화면이나 속도가 바뀌었어요.")
            }
            if item.renderAudio || s.hasFade || s.volume != 1 {
                return tr("Scene \(i + 1) has audio changes.", "\(i + 1)번째 장면의 소리가 바뀌었어요.")
            }
            if item.privacyUnavailable || item.head != nil || item.tail != nil || (item.renderAll && !options.forceRender.contains(i)) {
                return tr("Scene \(i + 1) needs encoding at the cut to exclude deleted frames.",
                          "지운 화면이 파일에 남지 않도록 \(i + 1)번째 장면의 자른 부분을 다시 만들어야 해요.")
            }
            if item.renderAll || s.needsRender { return tr("This edit needs encoding.", "이 편집에는 인코딩이 필요해요.") }
        }
        return nil
    }
}
