import AVFoundation

public struct ExportOptions: Sendable, Equatable {
    /// Re-encode the first GOP of every cut that starts between keyframes, so the footage the user deleted
    /// before the cut is not left in the file as hidden lead-in frames. Everything after the next keyframe is copied.
    public var privacyCut: Bool

    public init(privacyCut: Bool = true) { self.privacyCut = privacyCut }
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

    var headDuration: CMTime { head?.duration ?? .zero }
}

enum ExportPlanner {
    static func resolve(plan: EditPlan, grids: [SourceRef: FrameGrid], options: ExportOptions) -> [ResolvedSegment] {
        plan.segments.map { segment in
            let range = segment.range
            guard options.privacyCut, let grid = grids[segment.source] else { return ResolvedSegment(segment: segment, head: nil, copy: range) }

            // A copy may start where a key frame starts (or at the very beginning of the track): nothing earlier
            // has to be stored to decode it.
            let startsOnKeyFrame = grid.syncTimes.first.map { CMTimeCompare(range.start, $0) <= 0 } ?? true
                || grid.syncTimes.contains { CMTimeCompare($0, range.start) == 0 }
            if startsOnKeyFrame { return ResolvedSegment(segment: segment, head: nil, copy: range) }
            if grid.hasReordering { return ResolvedSegment(segment: segment, head: nil, copy: range, privacyUnavailable: true) }

            if let next = grid.syncTimes.first(where: { CMTimeCompare($0, range.start) > 0 }), CMTimeCompare(next, range.end) < 0 {
                return ResolvedSegment(segment: segment,
                                       head: CMTimeRange(start: range.start, end: next),
                                       copy: CMTimeRange(start: next, end: range.end))
            }
            // The whole cut sits inside one GOP.
            return ResolvedSegment(segment: segment, head: range, copy: nil)
        }
    }
}
