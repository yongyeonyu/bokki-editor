import CoreMedia
import Foundation

/// Rebuild layer coordinates at the edit boundary. The persisted coordinates remain
/// compatible with previous players and include deleted scenes, just like the filmstrip.
extension EditProject {
    public mutating func followSourceLayers(from old: EditProject) {
        guard id == old.id, !old.cuts.isEmpty, !cuts.isEmpty,
              !old.subtitleList.isEmpty || !old.audioList.isEmpty || !old.overlayList.isEmpty,
              old.cuts != cuts else { return }
        let map = SourceLayerMap(before: old, after: self)
        guard !map.isIdentity else { return }
        // Scene insertion and explicit layer edits already supply their own coordinates.
        if subtitles == old.subtitles {
            subtitles = old.subtitles?.flatMap { cue -> [SubtitleSegment] in
                guard let start = old.fullTimelineStart(of: cue) else { return [cue] }
                return map.parts(start, start + (cue.end.cmTime - cue.start.cmTime)).enumerated().map { i, part in
                    var copy = cue
                    if i != 0 { copy.id = UUID() }
                    copy.start = RationalTime(part.at)
                    copy.end = RationalTime(part.end)
                    copy.anchorClipID = nil
                    copy.anchorSource = nil
                    return copy
                }
            }
        }
        if overlays == old.overlays {
            overlays = old.overlays?.flatMap { map.media($0) }
        }
        if audioClips == old.audioClips {
            audioClips = old.audioClips?.flatMap { map.media($0) }
        }
    }
}

private protocol TimedMedia {
    var id: UUID { get set }
    var start: RationalTime { get set }
    var end: RationalTime { get set }
    var timelineStart: RationalTime { get set }
    mutating func trimFades(left: Bool, right: Bool)
}
extension OverlayClip: TimedMedia {
    fileprivate mutating func trimFades(left: Bool, right: Bool) {}
}
extension AudioClip: TimedMedia {
    fileprivate mutating func trimFades(left: Bool, right: Bool) {
        if left { fadeIn = 0 }
        if right { fadeOut = 0 }
    }
}

private struct SourceLayerMap {
    struct Part {
        let from: CMTime
        var to: CMTime
        let at: CMTime
        var end: CMTime
    }
    let before: EditProject
    let after: EditProject
    let starts: [CMTime]
    let destinations: [CMTime]
    let targets: [[Int]]
    let isIdentity: Bool
    let sequential: Bool
    let oldEnd: CMTime
    let newEnd: CMTime

    init(before: EditProject, after: EditProject) {
        self.before = before
        self.after = after
        starts = before.timelineStarts()
        destinations = after.timelineStarts()
        let old = before.cuts, new = after.cuts
        sequential = !before.hasExplicitPlacement && !old.contains { $0.transitionOut != nil }
        oldEnd = before.timelineDuration
        newEnd = after.timelineDuration
        let same = starts == destinations && zip(old, new).allSatisfy {
            $0.id == $1.id && $0.start == $1.start && $0.end == $1.end && $0.timelineDuration == $1.timelineDuration
        }
        // A trim moves the boundary of a ghost. The underlying source strip
        // stays intact, including when extending back across several ghosts.
        isIdentity = same || ((old.count != new.count || zip(old, new).allSatisfy { $0.id == $1.id }) && Self.sameStrip(old, new, starts, destinations))
        if isIdentity { targets = []; return }
        let indices = Dictionary(old.indices.map { (old[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        let survivors = Set(new.map(\.id))
        let removed = old.indices.filter { !survivors.contains(old[$0].id) }
        var mapping = [[Int]](repeating: [], count: old.count)
        for j in new.indices {
            let cut = new[j]
            if let i = indices[cut.id] {
                mapping[i].append(j)
                // Joining preserves the first ID. Only the following consumed occurrence joins it.
                if i + 1 < old.count, !survivors.contains(old[i+1].id),
                   old[i+1].clipID == cut.clipID, old[i].end == old[i+1].start, cut.end == old[i+1].end {
                    mapping[i+1].append(j)
                }
            } else if j > 0, let i = indices[new[j-1].id], cut.clipID == old[i].clipID,
                      cut.start == old[i].start, cut.end == old[i].end {
                mapping[i].append(j) // duplicate immediately after its original
            } else if let i = removed.first(where: {
                old[$0].clipID == cut.clipID && old[$0].start <= cut.start && cut.end <= old[$0].end
            }) {
                mapping[i].append(j) // both halves of a split acquire fresh IDs
            }
        }
        // Rebuilding a speed curve retains just its first ID. Pair the runs
        // by that occurrence, then sweep both sets of source boundaries.
        for j in new.indices {
            guard let i = indices[new[j].id],
                  old[i].speedGroup != nil || new[j].speedGroup != nil,
                  old[i].clipID == new[j].clipID, old[i].start == new[j].start else { continue }
            if let group = new[j].speedGroup, j > 0, new[j-1].speedGroup == group { continue }
            if let group = old[i].speedGroup, i > 0, old[i-1].speedGroup == group { continue }
            var x = i, y = j
            if let group = old[i].speedGroup {
                while x+1 < old.count && old[x+1].speedGroup == group { x += 1 }
            }
            if let group = new[j].speedGroup {
                while y+1 < new.count && new[y+1].speedGroup == group { y += 1 }
            }
            guard old[x].end == new[y].end else { continue }
            var k = j
            for h in i...x {
                mapping[h] = []
                while k < y && new[k].end <= old[h].start { k += 1 }
                var n = k
                while n <= y && new[n].start < old[h].end {
                    mapping[h].append(n)
                    n += 1
                }
            }
        }
        targets = mapping
    }

    static func sameStrip(_ a: [Cut], _ b: [Cut], _ x: [CMTime], _ y: [CMTime]) -> Bool {
        var i = 0, j = 0
        while i < a.count && j < b.count {
            let l = a[i], r = b[j]
            let start = max(x[i], y[j])
            let left = x[i] + l.timelineDuration, right = y[j] + r.timelineDuration
            guard l.clipID == r.clipID, l.speed == r.speed, l.timelapse == r.timelapse,
                  (x[i] == y[j] || (x[i] < y[j] ? r.gapBefore == nil : l.gapBefore == nil)),
                  l.start.cmTime + l.sourceOffset(forTimelineOffset: start - x[i]) ==
                    r.start.cmTime + r.sourceOffset(forTimelineOffset: start - y[j]) else { return false }
            if left <= right { i += 1 }
            if right <= left { j += 1 }
        }
        return i == a.count && j == b.count
    }

    func parts(_ start: CMTime, _ end: CMTime) -> [Part] {
        var result = [Part]()
        var cursor = start
        // Seek directly to the first intersecting cut for each caption in long edits.
        // Overlapping and explicitly placed material retains the original scan order.
        var first = 0
        if sequential {
            var high = starts.count
            while first < high {
                let mid = first + (high - first) / 2
                if starts[mid] + before.cuts[mid].timelineDuration <= start { first = mid + 1 }
                else { high = mid }
            }
        }
        for i in first..<before.cuts.count {
            let a = before.cuts[i]
            let boundary = starts[i]
            if boundary >= end { break }
            let stop = min(end, boundary + a.timelineDuration)
            if stop <= cursor { continue }
            if cursor < boundary {
                result.append(Part(from: cursor, to: boundary, at: cursor, end: boundary))
                cursor = boundary
            }
            if targets[i].isEmpty {
                // A base cut lifted into an overlay keeps its own coordinates.
                // Do not discard a caption or sound attached to that footage.
                result.append(Part(from: cursor, to: stop, at: cursor, end: stop))
            }
            let lo = a.start.cmTime + a.sourceOffset(forTimelineOffset: cursor - boundary)
            let hi = a.start.cmTime + a.sourceOffset(forTimelineOffset: stop - boundary)
            for j in targets[i] {
                let b = after.cuts[j]
                let l = max(lo, b.start.cmTime), h = min(hi, b.end.cmTime)
                guard l < h else { continue }
                let at = destinations[j] + b.timelineOffset(forSourceOffset: l - b.start.cmTime)
                let finish = destinations[j] + b.timelineOffset(forSourceOffset: h - b.start.cmTime)
                let from = l == lo ? cursor : boundary + a.timelineOffset(forSourceOffset: l - a.start.cmTime)
                let to = h == hi ? stop : boundary + a.timelineOffset(forSourceOffset: h - a.start.cmTime)
                if finish > at, to > from { result.append(Part(from: from, to: to, at: at, end: finish)) }
            }
            cursor = stop
            if cursor >= end { break }
        }
        if cursor < end {
            let delta = cursor >= oldEnd ? newEnd - oldEnd : .zero
            result.append(Part(from: cursor, to: end, at: cursor + delta, end: end + delta))
        }
        // Avoid generating hundreds of media tracks for one continuous bed.
        var joined = [Part]()
        for part in result.sorted(by: { $0.at < $1.at }) {
            if let last = joined.last, last.to == part.from && last.end == part.at {
                joined[joined.count-1].to = part.to
                joined[joined.count-1].end = part.end
            } else { joined.append(part) }
        }
        return joined
    }

    func media<T: TimedMedia>(_ item: T) -> [T] {
        let start = item.timelineStart.cmTime
        let end = start + (item.end.cmTime - item.start.cmTime)
        return parts(start, end).enumerated().map { i, part in
            var copy = item
            if i != 0 { copy.id = UUID() }
            copy.timelineStart = RationalTime(part.at)
            copy.start = RationalTime(item.start.cmTime + (part.from - start))
            // The soundtrack and overlay have their own playback rate. Never read past their source.
            copy.end = RationalTime(copy.start.cmTime + min(part.to - part.from, part.end - part.at))
            copy.trimFades(left: part.from > start, right: part.to < end)
            return copy
        }
    }
}
