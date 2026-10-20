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

    /// Start and end of every cut on the timeline, in cut order. A cut follows the previous cut of its track (less the dissolve
    /// into it), exactly as `timelineStart(ofCutAt:)` lays out a single-track project, so old projects come out the same; a
    /// cut with a `gapBefore` starts that much after the previous cut's end instead.
    public func placements() -> [Placement] {
        var ends: [UUID: CMTime] = [:]            // end of the last cut laid on each track
        var result: [Placement] = []
        for (index, cut) in cuts.enumerated() {
            let trackID = track(of: cut)
            var start = ends[trackID] ?? .zero
            let gap = cut.gapBefore.map { CMTimeCompare($0.cmTime, .zero) > 0 ? $0.cmTime : CMTime.zero } ?? .zero
            let explicit = CMTimeCompare(gap, .zero) > 0
            if explicit {
                start = CMTimeAdd(start, gap)
            } else {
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

    /// True when any cut has a gap before it. Projects without one use the
    /// original sequential code, unchanged.
    public var hasExplicitPlacement: Bool { cuts.contains { ($0.gapBefore.map { CMTimeCompare($0.cmTime, .zero) > 0 }) ?? false } }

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

    // MARK: - Gaps (empty stretches)

    /// The empty stretch that contains timeline position `t`: the cut it precedes and its range. nil when `t` is on a cut.
    public func gap(atTimeline t: CMTime) -> (cutIndex: Int, range: CMTimeRange)? {
        for place in placements() {
            guard let gap = cuts[place.cutIndex].gapBefore, CMTimeCompare(gap.cmTime, .zero) > 0 else { continue }
            let range = CMTimeRange(start: CMTimeSubtract(place.start, gap.cmTime), end: place.start)
            if CMTimeCompare(t, range.start) >= 0 && CMTimeCompare(t, range.end) < 0 { return (place.cutIndex, range) }
        }
        return nil
    }

    /// Adds `length` of empty timeline at position `t`: before the cut that starts there, inside the empty stretch that already
    /// holds `t` (it grows), or by splitting the cut under `t` (at the frame `snap` picks). Everything after moves later by `length`.
    /// A gap at the very end is refused: it would be empty output. Returns the id of the cut the gap precedes.
    @discardableResult
    public mutating func insertGap(atTimeline t: CMTime, length: CMTime, snap: (ClipRef, CMTime) -> CMTime) throws -> UUID {
        guard CMTimeCompare(length, .zero) > 0, !cuts.isEmpty, CMTimeCompare(t, .zero) >= 0 else { throw EditError.outsideTimeline }
        var index: Int
        if let inGap = gap(atTimeline: t) {
            index = inGap.cutIndex
        } else if let loc = location(atTimeline: t) {
            let cut = cuts[loc.index]
            guard let owner = clip(cut.clipID) else { throw EditError.cutNotFound }
            let at = snap(owner, loc.sourceTime)
            if CMTimeCompare(at, cut.start.cmTime) <= 0 { index = loc.index }
            else if CMTimeCompare(at, cut.end.cmTime) >= 0 { index = loc.index + 1 }
            else {
                var left = cut, right = cut
                left.id = UUID(); right.id = UUID()
                left.end = RationalTime(at)
                left.transitionOut = nil
                right.start = RationalTime(at)
                right.gapBefore = nil
                cuts.replaceSubrange(loc.index...loc.index, with: [left, right])
                index = loc.index + 1
            }
        } else { throw EditError.outsideTimeline }
        guard index < cuts.count else { throw EditError.outsideTimeline }
        let existing = cuts[index].gapBefore?.cmTime ?? .zero
        cuts[index].gapBefore = RationalTime(CMTimeAdd(existing, length))
        if let previous = cuts[..<index].lastIndex(where: { !$0.isDeleted }) { cuts[previous].transitionOut = nil }   // no dissolve across a gap
        touchModified()
        return cuts[index].id
    }

    /// Closes the empty stretch before a cut: the cut and everything after it move earlier.
    public mutating func removeGap(beforeCutID id: UUID) throws {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        guard let gap = cuts[index].gapBefore, CMTimeCompare(gap.cmTime, .zero) > 0 else { throw EditError.noGap }
        cuts[index].gapBefore = nil
        touchModified()
    }

    /// Sets the length of the empty stretch before a cut (zero removes it).
    public mutating func setGap(beforeCutID id: UUID, length: CMTime) throws {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        cuts[index].gapBefore = CMTimeCompare(length, .zero) > 0 ? RationalTime(length) : nil
        touchModified()
    }

    // MARK: - Moving a whole video

    /// Moves every cut of a video (in their own order, each with the gap before it) so the video stands right before the first cut
    /// of `targetClipID`; nil puts it at the end. Returns false when nothing changed.
    @discardableResult
    public mutating func moveClipCuts(clipID: UUID, before targetClipID: UUID?) throws -> Bool {
        guard clips.contains(where: { $0.id == clipID }) else { throw EditError.cutNotFound }
        let moving = cuts.filter { $0.clipID == clipID }
        guard !moving.isEmpty, targetClipID != clipID else { return false }
        var rest = cuts.filter { $0.clipID != clipID }
        let insertAt: Int
        if let targetClipID, let first = rest.firstIndex(where: { $0.clipID == targetClipID }) { insertAt = first } else { insertAt = rest.count }
        rest.insert(contentsOf: moving, at: insertAt)
        guard rest.map(\.id) != cuts.map(\.id) else { return false }
        let nextBefore = Dictionary(uniqueKeysWithValues: zip(cuts.dropLast().map(\.id), cuts.dropFirst().map(\.id)))
        cuts = rest
        // a dissolve belongs to a pair of neighbours: a cut that now has a different next cut loses it
        for i in cuts.indices where cuts[i].transitionOut != nil {
            if i + 1 >= cuts.count || nextBefore[cuts[i].id] != cuts[i + 1].id { cuts[i].transitionOut = nil }
        }
        touchModified()
        return true
    }
}
