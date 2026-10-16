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

/// One kept range of one source video: [start, end) on the source's own timeline.
public struct CutSegment: Codable, Hashable, Sendable {
    public var source: SourceRef
    public var start: RationalTime
    public var end: RationalTime

    public init(source: SourceRef, start: RationalTime, end: RationalTime) {
        self.source = source
        self.start = start
        self.end = end
    }

    /// Convenience for a plain local file.
    public init(source: URL, start: RationalTime, end: RationalTime) {
        self.init(source: SourceRef(url: source), start: start, end: end)
    }

    public var range: CMTimeRange { CMTimeRange(start: start.cmTime, end: end.cmTime) }
    public var duration: CMTime { range.duration }
}

/// The kept segments, in output order. Deleted ranges are simply not listed.
/// Segments may come from one source (cuts) or several (concatenation).
public struct EditPlan: Codable, Hashable, Sendable {
    public var segments: [CutSegment]

    public init(segments: [CutSegment]) { self.segments = segments }

    public var sources: [SourceRef] {
        var seen = Set<SourceRef>(), result: [SourceRef] = []
        for s in segments where seen.insert(s.source).inserted { result.append(s.source) }
        return result
    }

    public var totalDuration: CMTime {
        segments.reduce(CMTime.zero) { CMTimeAdd($0, $1.duration) }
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
