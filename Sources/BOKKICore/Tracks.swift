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
        var previousKept: Int?
        for (index, cut) in cuts.enumerated() {
            let trackID = track(of: cut)
            var start = ends[trackID] ?? .zero
            let gap = cut.gapBefore.map { CMTimeCompare($0.cmTime, .zero) > 0 ? $0.cmTime : CMTime.zero } ?? .zero
            let explicit = CMTimeCompare(gap, .zero) > 0
            if explicit {
                start = CMTimeAdd(start, gap)
            } else if !cut.isDeleted, let earlier = previousKept, cuts[earlier].transitionOut != nil,
                      track(of: cuts[earlier]) == trackID {
                // Only the immediately preceding kept cut can dissolve into this cut.
                start = CMTimeSubtract(start, dissolveLength(afterCutAt: earlier))
            }
            if !cut.isDeleted { previousKept = index }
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

    /// A deleted interval collapses to one output instant. An exact hit on that
    /// instant seeks to its right edge, including at the very end of playback.
    struct DeletedTimeIndex: Sendable {
        private struct Entry: Sendable {
            let range: CMTimeRange
            let output: CMTime
            let removedThroughEnd: CMTime
        }
        private let entries: [Entry]
        let duration: CMTime

        init(_ project: EditProject, placements: [Placement]) {
            duration = placements.reduce(CMTime.zero) { max($0, $1.end) }
            let deleted = placements.filter { project.cuts[$0.cutIndex].isDeleted && $0.end > $0.start }
                .sorted { $0.start < $1.start }
            var merged = [CMTimeRange]()
            for item in deleted {
                if let last = merged.last, item.start <= last.end {
                    merged[merged.count - 1] = CMTimeRange(start: last.start, end: max(last.end, item.end))
                } else {
                    merged.append(CMTimeRange(start: item.start, end: item.end))
                }
            }
            var removed = CMTime.zero
            entries = merged.map { range in
                let output = range.start - removed
                removed = removed + range.duration
                return Entry(range: range, output: output, removedThroughEnd: removed)
            }
        }

        private func lastEntry(at time: CMTime, output: Bool) -> Entry? {
            var low = 0, high = entries.count
            while low < high {
                let mid = low + (high - low) / 2
                let start = output ? entries[mid].output : entries[mid].range.start
                if start <= time { low = mid + 1 } else { high = mid }
            }
            return low == 0 ? nil : entries[low - 1]
        }

        func keptTime(_ time: CMTime) -> CMTime {
            guard let entry = lastEntry(at: time, output: false) else { return max(.zero, time) }
            return time <= entry.range.end ? entry.output : time - entry.removedThroughEnd
        }

        func timelineTime(_ time: CMTime) -> CMTime {
            let removed = lastEntry(at: time, output: true)?.removedThroughEnd ?? .zero
            return min(time + removed, duration)
        }

        /// A dissolve into a kept cut may start over a deleted cut. Never
        /// duplicate the overlap or put the deleted part back into a layer.
        func keptRanges(_ ordered: [Placement]) -> [CMTimeRange] {
            var ranges = [CMTimeRange]()
            var i = 0
            for place in ordered {
                var start = max(place.start, ranges.last?.end ?? .zero)
                while i < entries.count && entries[i].range.end <= start { i += 1 }
                while i < entries.count && entries[i].range.start < place.end {
                    let deleted = entries[i].range
                    if start < deleted.start { append(start, deleted.start) }
                    start = deleted.end
                    if start >= place.end { break }
                    i += 1
                }
                if start < place.end { append(start, place.end) }
            }
            func append(_ start: CMTime, _ end: CMTime) {
                if let last = ranges.last, start == last.end {
                    ranges[ranges.count - 1] = CMTimeRange(start: last.start, end: end)
                } else {
                    ranges.append(CMTimeRange(start: start, end: end))
                }
            }
            return ranges
        }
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
        let all = placements()
        let kept = all.filter { !cuts[$0.cutIndex].isDeleted }.sorted { $0.start < $1.start }
        return DeletedTimeIndex(self, placements: all).keptRanges(kept)
    }

    func genericKeptTime(forTimeline t: CMTime) -> CMTime {
        DeletedTimeIndex(self, placements: placements()).keptTime(t)
    }

    func genericTimelineTime(forKept k: CMTime) -> CMTime {
        DeletedTimeIndex(self, placements: placements()).timelineTime(k)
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
                left.transitionStyle = nil
                left.fadeOut = 0
                right.fadeIn = 0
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
