import AVFoundation

/// A JSON-friendly rational time (CMTime without flags/epoch).
public struct RationalTime: Codable, Hashable, Sendable, Comparable {
    public var value: Int64
    public var timescale: Int32

    public init(value: Int64, timescale: Int32) {
        self.value = value
        self.timescale = timescale
    }

    public init(_ time: CMTime) {
        self.init(value: time.value, timescale: time.timescale)
    }

    public var cmTime: CMTime { CMTime(value: value, timescale: timescale) }
    public var seconds: Double { cmTime.seconds }

    public static func < (a: RationalTime, b: RationalTime) -> Bool { CMTimeCompare(a.cmTime, b.cmTime) < 0 }
    public static func == (a: RationalTime, b: RationalTime) -> Bool { CMTimeCompare(a.cmTime, b.cmTime) == 0 }
    public func hash(into hasher: inout Hasher) {
        // Equal rationals must hash equally regardless of timescale.
        hasher.combine(cmTime.seconds)
    }
}

/// One kept range of one source video: [start, end) on the source's own timeline, played at `speed` with the
/// audio at `volume` (0 = muted). Anything other than 1x and unchanged volume is re-encoded on export.
public struct CutSegment: Codable, Hashable, Sendable {
    public var source: SourceRef
    public var start: RationalTime
    public var end: RationalTime
    public var speed: Double
    public var volume: Double
    /// A cross-dissolve into the NEXT segment, in seconds (0.1...1.0). The two segments overlap by that long; the overlap
    /// is the only part that is re-encoded (see `DissolvePlan`). Nil means a hard cut.
    public var transitionOut: Double?
    /// The look of that transition (nil: a dissolve).
    public var transitionStyle: TransitionStyle?
    /// The source is a clip this engine rendered itself (a dissolve) in the join's format: copied as is, never
    /// compared with the other clips, and not counted as original footage.
    public var prerendered: Bool
    /// Sound fade in / out at the ends of the segment, in seconds (0 = none).
    public var fadeIn: Double
    public var fadeOut: Double
    /// The sound's gain over this segment as points (output seconds from its start, fraction of `volume`), set when the
    /// segment is a PIECE of a faded cut (`DissolvePlan` shortens a cut under a dissolve, `OverlayPlan` splits one at an
    /// overlay): the piece then plays its share of the cut's fades, not fades of its own. Nil: the ramps of `fadeIn` /
    /// `fadeOut`. Not saved (a prepared plan only lives for one export).
    public var fadeShape: [FadePoint]? = nil
    /// An empty stretch of the timeline (a gap between cuts): black picture and silence for `duration`. It has no source file;
    /// `DissolvePlan.prepare` turns it into a short rendered clip, after which it is an ordinary `prerendered` segment.
    public var filler: Bool
    /// The segment is a timelapse of its range (`TimelapseBaker` turns it into a made clip before the export).
    public var timelapse: Timelapse? = nil
    /// The segment's pictures get a colour look (`LookBaker` turns the range into a made clip before the export).
    public var look: CutLook? = nil

    public init(source: SourceRef, start: RationalTime, end: RationalTime, speed: Double = 1, volume: Double = 1, transitionOut: Double? = nil,
                prerendered: Bool = false, fadeIn: Double = 0, fadeOut: Double = 0, filler: Bool = false) {
        self.source = source
        self.start = start
        self.end = end
        self.speed = speed
        self.volume = volume
        self.transitionOut = transitionOut
        self.prerendered = prerendered
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.filler = filler
    }

    /// A gap of `seconds` (black and silent).
    public static func gap(seconds: CMTime) -> CutSegment {
        CutSegment(source: SourceRef(id: "bokki-gap", url: URL(fileURLWithPath: "/dev/null/bokki-gap")), start: RationalTime(.zero), end: RationalTime(seconds), filler: true)
    }

    /// Convenience for a plain local file.
    public init(source: URL, start: RationalTime, end: RationalTime, speed: Double = 1, volume: Double = 1, transitionOut: Double? = nil) {
        self.init(source: SourceRef(url: source), start: start, end: end, speed: speed, volume: volume, transitionOut: transitionOut)
    }

    private enum CodingKeys: String, CodingKey { case source, start, end, speed, volume, transitionOut, transitionStyle, prerendered, fadeIn, fadeOut, filler, timelapse, look }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(SourceRef.self, forKey: .source)
        start = try c.decode(RationalTime.self, forKey: .start)
        end = try c.decode(RationalTime.self, forKey: .end)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        guard speed > 0, (speed * 1000).rounded() <= Double(Int32.max) else {
            throw DecodingError.dataCorruptedError(forKey: .speed, in: c, debugDescription: "Invalid playback speed")
        }
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        transitionOut = try c.decodeIfPresent(Double.self, forKey: .transitionOut)
        transitionStyle = try? c.decodeIfPresent(TransitionStyle.self, forKey: .transitionStyle)
        prerendered = try c.decodeIfPresent(Bool.self, forKey: .prerendered) ?? false
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        filler = try c.decodeIfPresent(Bool.self, forKey: .filler) ?? false
        timelapse = try? c.decodeIfPresent(Timelapse.self, forKey: .timelapse)
        if let lapse = timelapse, !lapse.hasValidTiming {
            throw DecodingError.dataCorruptedError(forKey: .timelapse, in: c, debugDescription: "Invalid timelapse interval or rate")
        }
        look = try? c.decodeIfPresent(CutLook.self, forKey: .look)
    }

    /// The range in the SOURCE.
    public var range: CMTimeRange { CMTimeRange(start: start.cmTime, end: end.cmTime) }
    public var sourceDuration: CMTime { range.duration }
    /// Length in the OUTPUT (the source range divided by the speed).
    /// A retimed length is rounded to a whole 1/600 s (the movie timescale of iPhone files), because every
    /// segment boundary of the output is stored in that unit; the speed is adjusted by under 0.05% to match.
    public var duration: CMTime {
        if let timelapse { return timelapse.timelineDuration(sourceDuration: sourceDuration) }
        return speed == 1 ? sourceDuration : retimedLength(sourceDuration, speed: speed)
    }
    /// True when the segment cannot be a plain copy.
    public var needsRender: Bool { timelapse != nil || look != nil || speed != 1 || volume != 1 }
    /// True when the sound's gain changes over the segment (a fade, or a piece of one).
    public var hasFade: Bool { fadeShape.map { $0.contains { abs($0.gain - 1) > 1e-9 } } ?? (fadeIn > 0 || fadeOut > 0) }
}

/// A video drawn over the base picture for a stretch of the output (see `OverlayPlan`). Only the overlapped part of the output is
/// re-encoded: the base segments around it stay copies.
public struct OverlaySegment: Codable, Hashable, Sendable {
    public var source: SourceRef
    public var start: RationalTime
    public var end: RationalTime
    /// Where it starts in the output.
    public var outputStart: RationalTime
    public var style: OverlayStyle
    /// 0 = silent (the default); anything else is mixed over the base sound.
    public var volume: Double
    /// Overlay lane: a higher lane is drawn over a lower one.
    public var lane: Int

    public init(source: SourceRef, start: RationalTime, end: RationalTime, outputStart: RationalTime, style: OverlayStyle = .default, volume: Double = 0, lane: Int = 0) {
        self.source = source; self.start = start; self.end = end; self.outputStart = outputStart; self.style = style; self.volume = volume; self.lane = lane
    }

    private enum CodingKeys: String, CodingKey { case source, start, end, outputStart, style, volume, lane }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(SourceRef.self, forKey: .source)
        start = try c.decode(RationalTime.self, forKey: .start); end = try c.decode(RationalTime.self, forKey: .end)
        outputStart = try c.decode(RationalTime.self, forKey: .outputStart)
        style = try c.decode(OverlayStyle.self, forKey: .style)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0
        lane = try c.decodeIfPresent(Int.self, forKey: .lane) ?? 0
    }

    public var range: CMTimeRange { CMTimeRange(start: start.cmTime, end: end.cmTime) }
    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
    public var outputEnd: CMTime { CMTimeAdd(outputStart.cmTime, duration) }
}

/// The kept segments, in output order. Deleted ranges are simply not listed.
/// Segments may come from one source (cuts) or several (concatenation).
public struct EditPlan: Codable, Hashable, Sendable {
    public var segments: [CutSegment]
    /// Videos drawn over the base picture (the overlay track); empty when there are none.
    public var overlays: [OverlaySegment]
    /// Sound laid over the output (music, a video's sound); mixed in after the export by `AudioMix`, picture untouched.
    public var audio: [AudioSegment]
    /// Subtitles at output times and how they look; drawn into the picture only when the export asks for it (`DissolvePlan.prepare(burnSubtitles:)`).
    public var subtitles: [SubtitleCue]
    public var subtitleStyle: SubtitleStyle

    // Rendered intermediates replace the camera URL, and can make a montage appear
    // to have a single source. Retain the original scope only for this prepared plan.
    // This is deliberately absent from CodingKeys and invalidated by picture edits.
    struct PreparedPicture: Hashable, Sendable {
        let source: SourceRef?
        let graded: Bool
        let segments: [CutSegment]
    }
    private var preparedPicture: PreparedPicture?

    var cameraSource: SourceRef? {
        guard overlays.isEmpty else { return nil }
        if let preparedPicture {
            return segments == preparedPicture.segments ? preparedPicture.source : nil
        }
        guard let first = segments.first?.source, segments.allSatisfy({
            !$0.prerendered && !$0.filler && $0.source.id == first.id && $0.source.url == first.url
        }) else { return nil }
        return first
    }
    var cameraLookBaked: Bool { preparedPicture?.graded ?? segments.contains { $0.look != nil } }
    var cameraPictureRendered: Bool { preparedPicture != nil || cameraLookBaked }

    func preparedPicture(from input: EditPlan) -> EditPlan {
        guard segments != input.segments || overlays != input.overlays else { return self }
        var plan = self
        plan.preparedPicture = PreparedPicture(source: input.cameraSource, graded: input.cameraLookBaked, segments: segments)
        return plan
    }

    public init(segments: [CutSegment], overlays: [OverlaySegment] = [], audio: [AudioSegment] = [], subtitles: [SubtitleCue] = [], subtitleStyle: SubtitleStyle = .default) {
        self.segments = segments; self.overlays = overlays; self.audio = audio; self.subtitles = subtitles; self.subtitleStyle = subtitleStyle
    }

    private enum CodingKeys: String, CodingKey { case segments, overlays, audio, subtitles, subtitleStyle }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        segments = try c.decode([CutSegment].self, forKey: .segments)
        overlays = try c.decodeIfPresent([OverlaySegment].self, forKey: .overlays) ?? []
        audio = try c.decodeIfPresent([AudioSegment].self, forKey: .audio) ?? []
        subtitles = try c.decodeIfPresent([SubtitleCue].self, forKey: .subtitles) ?? []
        subtitleStyle = try c.decodeIfPresent(SubtitleStyle.self, forKey: .subtitleStyle) ?? .default
    }

    public var sources: [SourceRef] {
        var seen = Set<SourceRef>(), result: [SourceRef] = []
        for s in segments where !s.filler && seen.insert(s.source).inserted { result.append(s.source) }
        return result
    }

    /// The user's own clips: the sources that take part in the format comparison (prerendered dissolves do not).
    public var originalSources: [SourceRef] {
        var seen = Set<SourceRef>(), result: [SourceRef] = []
        for s in segments where !s.prerendered && !s.filler && seen.insert(s.source).inserted { result.append(s.source) }
        if result.isEmpty {
            // everything was rendered (an overlay covers the whole picture): the rendered clips are the footage
            for s in segments where !s.filler && seen.insert(s.source).inserted { result.append(s.source) }
        }
        return result
    }

    public var totalDuration: CMTime {
        segments.reduce(CMTime.zero) { CMTimeAdd($0, $1.duration) }
    }

    /// Kept source seconds per source: how much of each clip the export carries, which decides the reference format.
    public var sourceWeights: [SourceRef: Double] {
        segments.reduce(into: [:]) { if !$1.filler { $0[$1.source, default: 0] += $1.sourceDuration.seconds } }
    }

    /// Output-timeline start of each segment.
    public var outputStarts: [CMTime] {
        var cursor = CMTime.zero, result: [CMTime] = []
        for s in segments { result.append(cursor); cursor = CMTimeAdd(cursor, s.duration) }
        return result
    }

    public static func load(from url: URL) throws -> EditPlan {
        try JSONDecoder().decode(EditPlan.self, from: Data(contentsOf: url))
    }
}

/// `length / speed`, rounded to a whole number of 1/600 s (never below one tick).
func retimedLength(_ length: CMTime, speed: Double) -> CMTime {
    let exact = CMTimeMultiplyByRatio(length, multiplier: 1000, divisor: Int32(max(1, (speed * 1000).rounded())))
    let rounded = CMTimeConvertScale(exact, timescale: 600, method: .roundHalfAwayFromZero)
    return CMTimeCompare(rounded, .zero) > 0 ? rounded : CMTime(value: 1, timescale: 600)
}
