import CoreMedia
import Foundation

/// A lane of the timeline. Video tracks stack (a higher `order` is drawn on top), audio tracks mix. Every project has the
/// two default tracks implicitly (`EditProject.effectiveTracks`), so projects saved before tracks existed need no migration:
/// all their cuts sit on the default video track, following one another.
public struct Track: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case video, audio }

    public static let defaultVideoID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!
    public static let defaultAudioID = UUID(uuidString: "00000000-0000-4000-8000-0000000000B1")!

    public var id: UUID
    public var kind: Kind
    /// Stacking order among tracks of the same kind: 0 is the bottom (V1 / A1).
    public var order: Int
    public var isMuted: Bool
    public var isHidden: Bool

    public init(id: UUID = UUID(), kind: Kind, order: Int, isMuted: Bool = false, isHidden: Bool = false) {
        self.id = id; self.kind = kind; self.order = order; self.isMuted = isMuted; self.isHidden = isHidden
    }

    public static let defaultVideo = Track(id: defaultVideoID, kind: .video, order: 0)
    public static let defaultAudio = Track(id: defaultAudioID, kind: .audio, order: 0)
}

/// Where one cut sits on the timeline.
public struct Placement: Equatable, Sendable {
    public var cutIndex: Int
    public var cutID: UUID
    public var trackID: UUID
    public var start: CMTime
    public var end: CMTime
    /// False for a cut that follows the one before it on its track (the magnetic layout every old project has).
    public var isExplicit: Bool
}

extension EditProject {
    /// The tracks of the project: the saved ones, or V1 and A1 when none were saved. V1 and A1 are always present.
    public var effectiveTracks: [Track] {
        var result = tracks ?? []
        if !result.contains(where: { $0.id == Track.defaultVideoID }) { result.append(.defaultVideo) }
        if !result.contains(where: { $0.id == Track.defaultAudioID }) { result.append(.defaultAudio) }
        return result.sorted { ($0.kind.rawValue, $0.order) < ($1.kind.rawValue, $1.order) }
    }

    /// The track a cut is on: its own, the default video track when none is set or the saved track no longer exists.
    public func track(of cut: Cut) -> UUID {
        guard let id = cut.trackID, effectiveTracks.contains(where: { $0.id == id }) else { return Track.defaultVideoID }
        return id
    }

    /// Start and end of every cut on the timeline, in cut order. A cut with an explicit `timelineStart` is where it says;
    /// any other follows the previous cut of its track (less the dissolve into it), exactly as `timelineStart(ofCutAt:)`
    /// lays out a single-track project, so old projects come out the same. Gaps (an explicit start after the previous end) are allowed.
    public func placements() -> [Placement] {
        var ends: [UUID: CMTime] = [:]            // end of the last cut laid on each track
        var result: [Placement] = []
        for (index, cut) in cuts.enumerated() {
            let trackID = track(of: cut)
            var start: CMTime
            let explicit = cut.timelineStart != nil
            if let placed = cut.timelineStart {
                start = placed.cmTime
            } else {
                start = ends[trackID] ?? .zero
                // a dissolve out of an earlier kept cut of the same track pulls this cut earlier by its length
                for earlier in cuts[..<index].indices where track(of: cuts[earlier]) == trackID && nextKeptIndex(after: earlier) == index {
                    start = CMTimeSubtract(start, dissolveLength(afterCutAt: earlier))
                }
            }
            let end = CMTimeAdd(start, cut.timelineDuration)
            ends[trackID] = end
            result.append(Placement(cutIndex: index, cutID: cut.id, trackID: trackID, start: start, end: end, isExplicit: explicit))
        }
        return result
    }

    /// End of the last cut on any track.
    public var placedDuration: CMTime {
        placements().reduce(CMTime.zero) { CMTimeMaximum($0, $1.end) }
    }

    /// Pairs of kept cuts on the same track whose time ranges overlap (not counting the overlap of a dissolve between neighbours;
    /// deleted cuts take no part: they are inert and a dissolve may lie over one).
    public func overlappingCuts() -> [(first: UUID, second: UUID)] {
        let all = placements()
        var pairs: [(UUID, UUID)] = []
        for (i, a) in all.enumerated() where !cuts[a.cutIndex].isDeleted {
            for b in all[(i + 1)...] where b.trackID == a.trackID && !cuts[b.cutIndex].isDeleted {
                let overlap = CMTimeCompare(a.start, b.end) < 0 && CMTimeCompare(b.start, a.end) < 0
                let dissolve = b.cutIndex == nextKeptIndex(after: a.cutIndex) && CMTimeCompare(dissolveLength(afterCutAt: a.cutIndex), .zero) > 0
                if overlap && !dissolve { pairs.append((a.cutID, b.cutID)) }
            }
        }
        return pairs
    }

    // MARK: - Timeline functions that honour explicit placement

    /// True when any cut has an explicit `timelineStart` (a project with gaps or free positions). Projects without one use the
    /// original sequential code, unchanged.
    public var hasExplicitPlacement: Bool { cuts.contains { $0.timelineStart != nil } }

    /// Deleted cuts as ranges of the full timeline, sorted, merged where they touch or overlap: the space the export closes up.
    func deletedRanges() -> [CMTimeRange] {
        var ranges = placements().filter { cuts[$0.cutIndex].isDeleted && CMTimeCompare($0.end, $0.start) > 0 }
            .map { CMTimeRange(start: $0.start, end: $0.end) }
            .sorted { CMTimeCompare($0.start, $1.start) < 0 }
        var merged: [CMTimeRange] = []
        for range in ranges {
            if let last = merged.last, CMTimeCompare(range.start, last.end) <= 0 {
                merged[merged.count - 1] = CMTimeRange(start: last.start, end: CMTimeMaximum(last.end, range.end))
            } else { merged.append(range) }
        }
        ranges = merged
        return ranges
    }

    func genericLocation(atTimeline t: CMTime) -> (index: Int, sourceTime: CMTime)? {
        let all = placements()
        guard CMTimeCompare(t, .zero) >= 0, !all.isEmpty else { return nil }
        var best: Placement?
        for place in all where CMTimeCompare(place.start, t) <= 0 && CMTimeCompare(t, place.end) < 0 {
            if best == nil || CMTimeCompare(place.start, best!.start) >= 0 { best = place }
        }
        if best == nil, CMTimeCompare(t, placedDuration) == 0 { best = all.max { CMTimeCompare($0.end, $1.end) < 0 } }
        guard let found = best else { return nil }                      // inside a gap
        let cut = cuts[found.cutIndex]
        return (found.cutIndex, CMTimeAdd(cut.start.cmTime, cut.sourceOffset(forTimelineOffset: CMTimeSubtract(t, found.start))))
    }

    func genericKeptTimelineRanges() -> [CMTimeRange] {
        var result: [CMTimeRange] = []
        for place in placements().filter({ !cuts[$0.cutIndex].isDeleted }).sorted(by: { CMTimeCompare($0.start, $1.start) < 0 }) {
            let range = CMTimeRange(start: place.start, end: place.end)
            if let last = result.last, CMTimeCompare(last.end, range.start) == 0 {
                result[result.count - 1] = CMTimeRange(start: last.start, end: range.end)
            } else { result.append(range) }
        }
        return result
    }

    /// Position on the output timeline (deleted cuts closed up, gaps kept) for a full-timeline position.
    func genericKeptTime(forTimeline t: CMTime) -> CMTime {
        var removed = CMTime.zero
        for range in deletedRanges() {
            if CMTimeCompare(t, range.start) <= 0 { break }
            removed = CMTimeAdd(removed, CMTimeSubtract(CMTimeMinimum(t, range.end), range.start))
        }
        return CMTimeMaximum(CMTimeSubtract(t, removed), .zero)
    }

    func genericTimelineTime(forKept k: CMTime) -> CMTime {
        var t = k
        for range in deletedRanges() where CMTimeCompare(t, range.start) >= 0 { t = CMTimeAdd(t, range.duration) }
        return CMTimeMinimum(t, placedDuration)         // past the end of what is kept: the end of the timeline
    }
}
