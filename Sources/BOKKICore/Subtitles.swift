import CoreMedia
import Foundation

/// A subtitle as it sits on the timeline now.
public struct ResolvedSubtitle: Identifiable, Sendable {
    public var segment: SubtitleSegment
    /// Full-timeline times (the timeline the editor draws).
    public var start: CMTime
    public var end: CMTime
    public var id: UUID { segment.id }
}

extension EditProject {
    public var subtitleList: [SubtitleSegment] { subtitles ?? [] }

    /// The kept footage under a full-timeline position: (video, source time), or nil over a gap, past the base or on a deleted cut.
    func footage(atTimeline t: CMTime) -> (clipID: UUID, source: CMTime)? {
        guard let loc = location(atTimeline: t), !cuts[loc.index].isDeleted else { return nil }
        return (cuts[loc.index].clipID, loc.sourceTime)
    }

    /// Where a subtitle starts on the full timeline now: following its footage, or its own time when it has no anchor. nil when its footage is gone.
    public func fullTimelineStart(of segment: SubtitleSegment) -> CMTime? {
        guard let clipID = segment.anchorClipID, let source = segment.anchorSource else { return segment.start.cmTime }
        for (index, cut) in cuts.enumerated() where !cut.isDeleted && cut.clipID == clipID
            && CMTimeCompare(source.cmTime, cut.start.cmTime) >= 0 && CMTimeCompare(source.cmTime, cut.end.cmTime) < 0 {
            return CMTimeAdd(timelineStart(ofCutAt: index), cut.timelineOffset(forSourceOffset: CMTimeSubtract(source.cmTime, cut.start.cmTime)))
        }
        return nil
    }

    /// A same-length source replacement must not hide a legacy source-anchored cue.
    public mutating func preserveCaptionsBeforeReplacing(_ cut: Cut) {
        guard let i = cuts.firstIndex(of: cut), var list = subtitles,
              list.contains(where: { $0.anchorClipID == cut.clipID }) else { return }
        let begin = timelineStart(ofCutAt: i)
        for j in list.indices where list[j].anchorClipID == cut.clipID {
            guard let start = fullTimelineStart(of: list[j]), start >= begin, start < begin + cut.timelineDuration else { continue }
            let duration = list[j].end.cmTime - list[j].start.cmTime
            list[j].start = RationalTime(start)
            list[j].end = RationalTime(start + duration)
            list[j].anchorClipID = nil
            list[j].anchorSource = nil
        }
        subtitles = list
    }

    /// The subtitles that are on the timeline, in time order.
    public func resolvedSubtitles() -> [ResolvedSubtitle] {
        subtitleList.compactMap { segment -> ResolvedSubtitle? in
            guard let start = fullTimelineStart(of: segment) else { return nil }
            return ResolvedSubtitle(segment: segment, start: start, end: CMTimeAdd(start, CMTimeSubtract(segment.end.cmTime, segment.start.cmTime)))
        }.sorted { CMTimeCompare($0.start, $1.start) < 0 }
    }

    /// The end of everything on the timeline: the base, overlays, sound and subtitles. The editor can be explored up to here.
    public var extendedDuration: CMTime {
        var end = timelineDuration
        for overlay in overlayList { end = CMTimeMaximum(end, overlay.timelineEnd) }
        for clip in audioList { end = CMTimeMaximum(end, clip.timelineEnd) }
        for subtitle in resolvedSubtitles() { end = CMTimeMaximum(end, subtitle.end) }
        return end
    }

    /// Times (seconds, full timeline) that moving things stick to: the start, every cut, overlay, sound and subtitle edge, the end.
    /// `excluding` leaves out the item being dragged.
    public func snapPoints(excluding id: UUID? = nil) -> [Double] { snapCandidates(excluding: id).map(\.seconds) }

    /// Prepared once per edit for repeated playhead moves. Equal distances
    /// follow the original candidate order, just like min(by:) on snapPoints.
    public struct ScrubIndex: Sendable {
        private let points: [(offset: Int, element: Double)]

        public init(_ project: EditProject) {
            // Plain neighbouring cuts share one boundary. Keep the timeline
            // ends first for ties, then visit each interior edge once.
            if project.overlayList.isEmpty, project.audioList.isEmpty, project.subtitleList.isEmpty,
               project.cuts.allSatisfy({ $0.transitionOut == nil && $0.trackID == nil && $0.gapBefore == nil }) {
                var edges: [Double] = [0, 0]
                edges.reserveCapacity(project.cuts.count + 2)
                var end = CMTime.zero
                for cut in project.cuts {
                    edges.append(end.seconds)
                    end = end + cut.timelineDuration
                }
                edges[1] = end.seconds
                self.init(points: edges)
            } else {
                self.init(points: project.snapPoints())
            }
        }

        init(points: [Double]) {
            let sorted = points.enumerated().filter { $0.element.isFinite }.sorted { $0.element < $1.element }
            var unique = [(offset: Int, element: Double)]()
            for point in sorted where unique.last?.element != point.element { unique.append(point) }
            self.points = unique
        }

        public func nearest(to time: Double) -> Double? {
            guard time.isFinite, !points.isEmpty else { return nil }
            var lo = 0, hi = points.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if points[mid].element < time { lo = mid + 1 } else { hi = mid }
            }
            if lo == 0 { return points[0].element }
            if lo == points.count { return points[lo - 1].element }
            let left = points[lo - 1], right = points[lo]
            let a = time - left.element, b = right.element - time
            return a < b || (a == b && left.offset < right.offset) ? left.element : right.element
        }
    }

    /// What a dragged edge sticks to, with a rank for ties: a cut boundary (3) beats the start or end of a layer (1) and the
    /// timeline's own ends (0); the playhead (2) is added by the editor. Same list, same ranks, for every drag.
    public func snapCandidates(excluding id: UUID? = nil) -> [(seconds: Double, rank: Int)] {
        // the timeline's end without the dragged piece: its own end is where it started, not a place to stick to
        var end = timelineDuration
        for overlay in overlayList where overlay.id != id { end = CMTimeMaximum(end, overlay.timelineEnd) }
        for clip in audioList where clip.id != id { end = CMTimeMaximum(end, clip.timelineEnd) }
        let captions = resolvedSubtitles()
        for subtitle in captions where subtitle.id != id { end = CMTimeMaximum(end, subtitle.end) }
        var points: [(seconds: Double, rank: Int)] = [(0, 0), (end.seconds, 0)]
        for place in placements() { points.append((place.start.seconds, 3)); points.append((place.end.seconds, 3)) }
        for overlay in overlayList where overlay.id != id { points.append((overlay.timelineStart.seconds, 1)); points.append((overlay.timelineEnd.seconds, 1)) }
        for clip in audioList where clip.id != id { points.append((clip.timelineStart.seconds, 1)); points.append((clip.timelineEnd.seconds, 1)) }
        for subtitle in captions where subtitle.id != id { points.append((subtitle.start.seconds, 1)); points.append((subtitle.end.seconds, 1)) }
        return points
    }

    // MARK: - Editing subtitles

    /// Whether `range` overlaps another subtitle (there is one subtitle lane).
    func subtitleOverlaps(_ range: CMTimeRange, excluding id: UUID?) -> Bool {
        resolvedSubtitles().contains { $0.id != id && CMTimeCompare($0.start, range.end) < 0 && CMTimeCompare(range.start, $0.end) < 0 }
    }

    /// Subtitles keep their own place on the timeline: editing the footage before them does not push them (they are never anchored to footage).
    private func anchored(_ segment: SubtitleSegment, at t: CMTime) -> SubtitleSegment {
        var result = segment
        result.anchorClipID = nil; result.anchorSource = nil
        return result
    }

    /// Adds a subtitle at `t` that fills the free space after it, at most `maxLength` (3 s by default). Throws when `t` is inside another subtitle
    /// or the free space is shorter than 0.2 s.
    @discardableResult
    public mutating func addSubtitleFitting(text: String, atTimeline t: CMTime, maxLength: Double = 3) throws -> UUID {
        let start = CMTimeMaximum(t, .zero)
        let next = resolvedSubtitles().filter { CMTimeCompare($0.end, start) > 0 }
        if let first = next.first, CMTimeCompare(first.start, start) <= 0 { throw EditError.laneFull }
        var length = maxLength
        if let first = next.first { length = min(length, first.start.seconds - start.seconds) }
        guard length >= 0.2 else { throw EditError.laneFull }
        return try addSubtitle(text: text, atTimeline: start, length: CMTime(seconds: length, preferredTimescale: 600))
    }

    /// One cue of an SRT file: times in seconds, the text without its tags, and the look the tags asked for.
    public struct SRTCue: Equatable, Sendable {
        public var start: Double, end: Double, text: String
        public var bold = false, italic = false
        /// `#RRGGBB` from `<font color>`, nil without one.
        public var color: String?
    }

    /// Reads SubRip text: (start, end, text) in seconds, with the formatting tags taken out of the text.
    public static func parseSRT(_ text: String) -> [(start: Double, end: Double, text: String)] {
        parseSRTCues(text).map { ($0.start, $0.end, $0.text) }
    }

    /// Reads SubRip text with its formatting. `<b>`, `<i>` and `<font color>` (and the `{\\b1}` / `{\\i1}` of ASS-style
    /// files) are taken out of the text and become the look of the whole subtitle, since a subtitle here has one look; `<u>`,
    /// `<font face/size>` and other `{\\…}` codes are only taken out.
    public static func parseSRTCues(_ text: String) -> [SRTCue] {
        func seconds(_ s: Substring) -> Double? {
            let parts = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
            guard parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2]) else { return nil }
            return h * 3600 + m * 60 + sec
        }
        var result: [SRTCue] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
        // a line with only spaces still ends a block
        let blocks = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? "" : String($0) }
            .joined(separator: "\n").components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let at = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[at].components(separatedBy: "-->")
            guard times.count == 2, let a = seconds(Substring(times[0])), let b = seconds(Substring(times[1].split(separator: " ").first ?? "")), b > a else { continue }
            var cue = SRTCue(start: a, end: b, text: "")
            let body = styled(lines[(at + 1)...].joined(separator: "\n"), into: &cue)
            cue.text = body
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(cue) }
        }
        return result
    }

    /// The text without its tags; the tags' look goes into `cue`.
    private static func styled(_ body: String, into cue: inout SRTCue) -> String {
        var out = ""
        var rest = Substring(body)
        while let open = rest.firstIndex(where: { $0 == "<" || $0 == "{" }) {
            out += rest[..<open]
            let closer: Character = rest[open] == "<" ? ">" : "}"
            guard let close = rest[open...].firstIndex(of: closer) else { out += rest[open...]; rest = ""; break }
            let inside = rest[rest.index(after: open)..<close]
            let tag = inside.lowercased().trimmingCharacters(in: .whitespaces)
            if closer == ">" {
                // only things that look like tags are taken out; "a < b > c" stays as it is
                let name = tag.drop { $0 == "/" }.prefix { $0.isLetter }
                guard inside.first?.isWhitespace == false, ["b", "i", "u", "s", "font"].contains(String(name)) else { out += rest[open...close]; rest = rest[rest.index(after: close)...]; continue }
                if tag == "b" { cue.bold = true }
                if tag == "i" { cue.italic = true }
                if name == "font", !tag.hasPrefix("/"), let color = fontColor(tag) { cue.color = cue.color ?? color }
            } else if tag.hasPrefix("\\") {
                if tag.contains("\\b1") { cue.bold = true }
                if tag.contains("\\i1") { cue.italic = true }
            } else {
                out += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        out += rest
        return out
    }

    /// The colour of a `font color="…"` tag as `#RRGGBB`: hex, or one of the common colour names.
    private static func fontColor(_ tag: String) -> String? {
        guard let range = tag.range(of: "color") else { return nil }
        let value = tag[range.upperBound...].drop { $0 == " " || $0 == "=" || $0 == "\"" || $0 == "'" }
            .prefix { $0 != "\"" && $0 != "'" && $0 != " " }
        let names = ["white": "#FFFFFF", "black": "#000000", "red": "#FF0000", "green": "#00FF00", "lime": "#00FF00", "blue": "#0000FF",
                     "yellow": "#FFFF00", "cyan": "#00FFFF", "aqua": "#00FFFF", "magenta": "#FF00FF", "fuchsia": "#FF00FF",
                     "orange": "#FFA500", "gray": "#808080", "grey": "#808080", "silver": "#C0C0C0", "pink": "#FFC0CB", "purple": "#800080"]
        return names[String(value)] ?? SubtitleStyle.normalizedColor(String(value))
    }

    /// What to do with subtitles already on the timeline that an imported SRT cue runs into.
    public enum SRTOverlap: Sendable { case keepExisting, replaceExisting }

    /// The text of an SRT file: UTF-16 when it starts with a byte-order mark, otherwise UTF-8, otherwise the Korean code
    /// page (CP949 / EUC-KR, what Korean subtitle sites and older tools write). nil when none of them reads it.
    public static func decodeSRT(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(2))
        if bytes == [0xFF, 0xFE] || bytes == [0xFE, 0xFF] { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0422)))
        return String(data: data, encoding: cp949)
    }

    /// The full-timeline position of a time in the exported video, as SRT files give it: `timelineTime(forKept:)`, and past the
    /// end of the kept footage the time runs on from the end of the timeline (a subtitle may outlast the picture).
    func timelineTime(forSRT t: CMTime) -> CMTime {
        let keptEnd = keptTime(forTimeline: timelineDuration)
        guard CMTimeCompare(t, keptEnd) >= 0 else { return timelineTime(forKept: t) }
        return CMTimeAdd(timelineDuration, CMTimeSubtract(t, keptEnd))
    }

    /// The SRT cues on the full timeline: times in the file are output times, mapped past the deleted cuts.
    func srtCues(_ text: String) -> [(range: CMTimeRange, text: String, cue: SRTCue)] {
        // A cue ending exactly on a join belongs to the left edge. A cue starting
        // there belongs to the right edge. SRT rounds fractional frames to milliseconds.
        let ranges = keptTimelineRanges()
        var edges: [String: (left: CMTime, right: CMTime)] = [:]
        for (i, range) in ranges.enumerated() where range.end < timelineDuration {
            let right = i + 1 < ranges.count ? ranges[i + 1].start : timelineDuration
            guard right > range.end, keptTime(forTimeline: right) == keptTime(forTimeline: range.end) else { continue }
            edges[Self.srtTime(keptTime(forTimeline: range.end))] = (range.end, right)
        }
        return Self.parseSRTCues(text).compactMap { cue in
            let a = CMTime(seconds: cue.start, preferredTimescale: 1000)
            let b = CMTime(seconds: cue.end, preferredTimescale: 1000)
            guard a.isNumeric, b.isNumeric, a >= .zero else { return nil }
            let start = edges[Self.srtTime(a)]?.right ?? timelineTime(forSRT: a)
            let end = edges[Self.srtTime(b)]?.left ?? timelineTime(forSRT: b)
            guard CMTimeCompare(end, start) > 0 else { return nil }
            return (CMTimeRange(start: start, end: end), cue.text, cue)
        }
    }

    /// How many subtitles already on the timeline an import of `text` would run into.
    public func srtOverlapCount(_ text: String) -> Int {
        let cues = srtCues(text)
        return resolvedSubtitles().filter { existing in
            cues.contains { CMTimeCompare(existing.start, $0.range.end) < 0 && CMTimeCompare($0.range.start, existing.end) < 0 }
        }.count
    }

    /// Puts the subtitles of an SRT file on the timeline at the times in the file (output times, see `timelineTime(forKept:)`).
    /// With `.keepExisting` a cue that runs into a subtitle already there is skipped; with `.replaceExisting` those subtitles
    /// are removed first. Cues that overlap an earlier cue of the same file are skipped either way.
    /// Returns (added, skipped, replaced).
    @discardableResult
    public mutating func importSRT(_ text: String, overlap: SRTOverlap = .keepExisting) -> (added: Int, skipped: Int, replaced: Int) {
        let cues = srtCues(text)
        var replaced = 0
        if overlap == .replaceExisting {
            let hit = Set(resolvedSubtitles().filter { existing in
                cues.contains { CMTimeCompare(existing.start, $0.range.end) < 0 && CMTimeCompare($0.range.start, existing.end) < 0 }
            }.map(\.id))
            if !hit.isEmpty {
                subtitles = subtitleList.filter { !hit.contains($0.id) }
                if subtitles?.isEmpty == true { subtitles = nil }
                replaced = hit.count
                touchModified()
            }
        }
        var added = 0, skipped = 0
        for cue in cues {
            guard let id = try? addSubtitle(text: cue.text, atTimeline: cue.range.start, length: cue.range.duration) else { skipped += 1; continue }
            added += 1
            // the file's formatting becomes this subtitle's own look, on top of the project's default
            if cue.cue.bold || cue.cue.italic || cue.cue.color != nil {
                var style = effectiveSubtitleStyle
                style.bold = style.bold || cue.cue.bold
                style.italic = style.italic || cue.cue.italic
                if let color = cue.cue.color { style.color = color }
                try? setSubtitleStyle(id: id, style: style)
            }
        }
        return (added, skipped, replaced)
    }

    /// Adds a subtitle of `length` at full-timeline position `t`, attached to the footage there (if any).
    @discardableResult
    public mutating func addSubtitle(text: String, atTimeline t: CMTime, length: CMTime) throws -> UUID {
        let start = CMTimeMaximum(t, .zero)
        guard !subtitleOverlaps(CMTimeRange(start: start, duration: length), excluding: nil) else { throw EditError.laneFull }
        let segment = anchored(SubtitleSegment(start: RationalTime(start), end: RationalTime(CMTimeAdd(start, length)), text: text), at: start)
        subtitles = subtitleList + [segment]
        touchModified()
        return segment.id
    }

    public mutating func setSubtitleText(id: UUID, text: String) throws {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        subtitles![i].text = text
        touchModified()
    }

    /// Moves a subtitle so it starts at `t`; it attaches to the footage under the new place.
    public mutating func moveSubtitle(id: UUID, toTimeline t: CMTime) throws {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        let segment = subtitles![i]
        let length = CMTimeSubtract(segment.end.cmTime, segment.start.cmTime)
        var start = CMTimeMaximum(t, .zero)
        // a subtitle never overlaps another: it stops against the neighbour it is pushed into
        let others = resolvedSubtitles().filter { $0.id != id }
        if let prev = others.last(where: { CMTimeCompare($0.start, start) <= 0 }), CMTimeCompare(prev.end, start) > 0 { start = prev.end }
        if let next = others.first(where: { CMTimeCompare($0.start, start) > 0 }), CMTimeCompare(CMTimeAdd(start, length), next.start) > 0 { start = CMTimeSubtract(next.start, length) }
        guard CMTimeCompare(start, .zero) >= 0, !subtitleOverlaps(CMTimeRange(start: start, duration: length), excluding: id) else { throw EditError.laneFull }
        var moved = segment
        moved.start = RationalTime(start); moved.end = RationalTime(CMTimeAdd(start, length))
        subtitles![i] = anchored(moved, at: start)
        touchModified()
    }

    /// Trims a subtitle from either side; what stays keeps its place on the timeline (at least 0.2 s remain).
    public mutating func trimSubtitleEdge(id: UUID, edge: Edge, bySeconds delta: Double) throws {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }), let startTime = resolvedSubtitles().first(where: { $0.id == id })?.start else { throw EditError.cutNotFound }
        var segment = subtitles![i]
        let minimum = 0.2
        let length = segment.duration
        switch edge {
        case .start:
            var moved = min(max(delta, -startTime.seconds), length - minimum)
            let prev = resolvedSubtitles().last(where: { $0.id != id && CMTimeCompare($0.end, startTime) <= 0 })
            if let prev { moved = max(moved, prev.end.seconds - startTime.seconds) }
            // the end stays exactly where it was and the start never rounds into the neighbour: rounded to 1/600 s, a
            // subtitle touching the next one (SRT times are 1/1000 s) overlapped it by a hair and the trim was refused
            var newStart = CMTime(seconds: startTime.seconds + moved, preferredTimescale: 600)
            if let prev { newStart = CMTimeMaximum(newStart, prev.end) }
            let end = CMTimeAdd(startTime, CMTimeSubtract(segment.end.cmTime, segment.start.cmTime))
            guard !subtitleOverlaps(CMTimeRange(start: newStart, end: end), excluding: id) else { throw EditError.laneFull }
            segment.start = RationalTime(newStart)
            segment.end = RationalTime(end)
            subtitles![i] = anchored(segment, at: newStart)
        case .end:
            var newLength = max(length + delta, minimum)
            let endTime = startTime.seconds + length
            let next = resolvedSubtitles().first(where: { $0.id != id && $0.start.seconds >= endTime - 0.002 })
            if let next { newLength = min(newLength, next.start.seconds - startTime.seconds) }
            newLength = max(newLength, minimum)
            var newEnd = CMTime(seconds: startTime.seconds + newLength, preferredTimescale: 600)
            if let next { newEnd = CMTimeMinimum(newEnd, next.start) }
            guard !subtitleOverlaps(CMTimeRange(start: startTime, end: newEnd), excluding: id) else { throw EditError.laneFull }
            segment.start = RationalTime(startTime)
            segment.end = RationalTime(newEnd)
            subtitles![i] = segment
        }
        touchModified()
    }

    /// Sets a subtitle's start and end (full-timeline seconds), as the time popup does. At least 0.2 s remain. The start
    /// never goes before the previous subtitle's end. With `pushFollowing`, every later subtitle moves by as much as the end
    /// moved (the gaps between them stay); without it, the end stops at the next subtitle. Returns the times it got.
    @discardableResult
    public mutating func setSubtitleTime(id: UUID, start: Double, end: Double, pushFollowing: Bool = false) throws -> (start: Double, end: Double) {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }),
              let current = resolvedSubtitles().first(where: { $0.id == id }) else { throw EditError.cutNotFound }
        let minimum = 0.2
        let tick = { (s: Double) in (s * 600).rounded() / 600 }
        let others = resolvedSubtitles().filter { $0.id != id }
        let oldStart = current.start.seconds, oldEnd = current.end.seconds
        // subtitles never overlap, so the ones starting before this one end before it and the rest come after it
        let previousEnd = others.last(where: { $0.start.seconds < oldStart })?.end.seconds ?? 0
        let following = others.filter { $0.start.seconds > oldStart }
        var newStart = tick(max(start, previousEnd, 0))
        var newEnd = tick(end)
        if !pushFollowing, let next = following.first { newEnd = min(newEnd, next.start.seconds) }
        if newEnd - newStart < minimum {
            newEnd = newStart + minimum
            if !pushFollowing, let next = following.first, newEnd > next.start.seconds {
                newEnd = next.start.seconds
                newStart = max(newEnd - minimum, previousEnd)
            }
            guard newEnd - newStart >= minimum - 0.0005 else { throw EditError.laneFull }
        }
        var segment = subtitles![i]
        segment.start = RationalTime(CMTime(seconds: newStart, preferredTimescale: 600))
        segment.end = RationalTime(CMTime(seconds: newEnd, preferredTimescale: 600))
        subtitles![i] = segment
        if pushFollowing {
            let delta = newEnd - oldEnd
            if delta != 0 {
                for later in following {
                    guard let k = subtitleList.firstIndex(where: { $0.id == later.id }) else { continue }
                    let s = max(later.start.seconds + delta, newEnd)
                    let length = later.end.seconds - later.start.seconds
                    subtitles![k].start = RationalTime(CMTime(seconds: tick(s), preferredTimescale: 600))
                    subtitles![k].end = RationalTime(CMTime(seconds: tick(s + length), preferredTimescale: 600))
                }
            }
        }
        touchModified()
        return (newStart, newEnd)
    }

    /// Where a subtitle is cut in time when its words are cut at character `textAt` (the split at the typing cursor): the same
    /// fraction of its time as of its text, keeping a tenth of a second on each side. nil when it is too short to split.
    public func subtitleSplitTime(id: UUID, textAt: Int) -> CMTime? {
        guard let s = resolvedSubtitles().first(where: { $0.id == id }) else { return nil }
        let start = s.start.seconds, end = s.end.seconds
        guard end - start >= 0.2 else { return nil }
        let count = max(s.segment.text.count, 1)
        let fraction = min(max(Double(textAt) / Double(count), 0), 1)
        let at = min(max(start + (end - start) * fraction, start + 0.1), end - 0.1)
        return CMTime(seconds: (at * 600).rounded() / 600, preferredTimescale: 600)
    }

    /// Where the words of a subtitle are cut when it is split at `t`, as FINALiER does it: at the same fraction of the text as
    /// `t` is of the subtitle's time (a character index into `text`).
    public func subtitleTextSplitIndex(id: UUID, atTimeline t: CMTime) -> Int? {
        guard let resolved = resolvedSubtitles().first(where: { $0.id == id }) else { return nil }
        let text = resolved.segment.text
        let total = CMTimeSubtract(resolved.end, resolved.start).seconds
        guard total > 0 else { return 0 }
        let fraction = min(max(CMTimeSubtract(t, resolved.start).seconds / total, 0), 1)
        return Int((Double(text.count) * fraction).rounded())
    }

    /// Splits a subtitle in two at `t`. The words are cut at character `textAt` (nil: at the same fraction of the text as
    /// `t` is of the time, `subtitleTextSplitIndex`); the spaces at the cut are dropped from both halves. Each half keeps at
    /// least a tenth of a second. Returns the ids of the two halves.
    @discardableResult
    public mutating func splitSubtitle(id: UUID, atTimeline t: CMTime, textAt: Int? = nil) throws -> (left: UUID, right: UUID) {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }), let resolved = resolvedSubtitles().first(where: { $0.id == id }) else { throw EditError.cutNotFound }
        let minimum = CMTime(value: 60, timescale: 600)
        guard CMTimeCompare(CMTimeSubtract(t, resolved.start), minimum) >= 0, CMTimeCompare(CMTimeSubtract(resolved.end, t), minimum) >= 0 else { throw EditError.onBoundary }
        var left = subtitles![i], right = subtitles![i]
        right.id = UUID()
        left.start = RationalTime(resolved.start); left.end = RationalTime(t)
        right.start = RationalTime(t); right.end = RationalTime(resolved.end)
        let text = resolved.segment.text
        let cut = min(max(textAt ?? subtitleTextSplitIndex(id: id, atTimeline: t) ?? 0, 0), text.count)
        let index = text.index(text.startIndex, offsetBy: cut)
        left.text = String(text[..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
        right.text = String(text[index...]).trimmingCharacters(in: .whitespacesAndNewlines)
        left = anchored(left, at: resolved.start)
        right = anchored(right, at: t)
        subtitles!.replaceSubrange(i...i, with: [left, right])
        touchModified()
        return (left.id, right.id)
    }

    /// Swaps two subtitles in time: each takes the other's place in the order, and the space between them stays where it
    /// was (the earlier one's start and the later one's end do not move).
    public mutating func swapSubtitles(_ a: UUID, _ b: UUID) throws {
        let all = resolvedSubtitles()
        guard a != b, let ra = all.first(where: { $0.id == a }), let rb = all.first(where: { $0.id == b }),
              let ia = subtitleList.firstIndex(where: { $0.id == a }), let ib = subtitleList.firstIndex(where: { $0.id == b }) else { throw EditError.cutNotFound }
        let (first, second) = CMTimeCompare(ra.start, rb.start) <= 0 ? (ra, rb) : (rb, ra)
        // nothing may sit between the two: only neighbours trade places
        guard !all.contains(where: { $0.id != a && $0.id != b && CMTimeCompare($0.start, first.end) >= 0 && CMTimeCompare($0.end, second.start) <= 0 }) else { throw EditError.laneFull }
        let firstLength = CMTimeSubtract(first.end, first.start), secondLength = CMTimeSubtract(second.end, second.start)
        let newSecondStart = first.start                                   // the later one moves to the front
        let newFirstStart = CMTimeSubtract(second.end, firstLength)        // the earlier one ends where the later one ended
        func place(_ index: Int, at start: CMTime, length: CMTime) {
            var segment = subtitles![index]
            segment.start = RationalTime(start); segment.end = RationalTime(CMTimeAdd(start, length))
            subtitles![index] = anchored(segment, at: start)
        }
        let (iFirst, iSecond) = first.id == a ? (ia, ib) : (ib, ia)
        place(iSecond, at: newSecondStart, length: secondLength)
        place(iFirst, at: newFirstStart, length: firstLength)
        touchModified()
    }

    public mutating func removeSubtitle(id: UUID) throws {
        guard subtitleList.contains(where: { $0.id == id }) else { throw EditError.cutNotFound }
        subtitles = subtitleList.filter { $0.id != id }
        if subtitles?.isEmpty == true { subtitles = nil }
        touchModified()
    }

    // MARK: - SRT

    /// The subtitles as an SRT file, on the OUTPUT timeline (deleted cuts closed up, as in the exported video). Hidden and empty ones are left out.
    public func srt() -> String {
        var blocks: [String] = []
        for subtitle in resolvedSubtitles() where !subtitle.segment.isGap && !subtitle.segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let start = keptTime(forTimeline: subtitle.start), end = keptTime(forTimeline: subtitle.end)
            guard CMTimeCompare(end, start) > 0 else { continue }
            blocks.append("\(blocks.count + 1)\n\(Self.srtTime(start)) --> \(Self.srtTime(end))\n\(subtitle.segment.text)")
        }
        return blocks.joined(separator: "\n\n") + (blocks.isEmpty ? "" : "\n")
    }

    static func srtTime(_ t: CMTime) -> String {
        let total = max(Int((t.seconds * 1000).rounded()), 0)
        return String(format: "%02d:%02d:%02d,%03d", total / 3_600_000, total / 60_000 % 60, total / 1000 % 60, total % 1000)
    }
}

// MARK: - Splitting the other layers at the playhead

extension EditProject {
    /// Splits an overlay at full-timeline position `t`: two overlays, the second starting at `t` (a frame of its own pace is not needed:
    /// the picture just continues).
    public mutating func splitOverlay(overlayID: UUID, atTimeline t: CMTime) throws {
        guard let i = overlayList.firstIndex(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        let overlay = overlays![i]
        guard CMTimeCompare(t, overlay.timelineStart.cmTime) > 0, CMTimeCompare(t, overlay.timelineEnd) < 0 else { throw EditError.onBoundary }
        let offset = CMTimeSubtract(t, overlay.timelineStart.cmTime)
        let cutSource = CMTimeAdd(overlay.start.cmTime, offset)
        var left = overlay, right = overlay
        right.id = UUID()
        left.end = RationalTime(cutSource)
        right.start = RationalTime(cutSource)
        right.timelineStart = RationalTime(t)
        overlays!.replaceSubrange(i...i, with: [left, right])
        touchModified()
    }

    public mutating func splitAudio(audioID: UUID, atTimeline t: CMTime) throws {
        guard let i = audioList.firstIndex(where: { $0.id == audioID }) else { throw EditError.cutNotFound }
        let clip = audioClips![i]
        guard CMTimeCompare(t, clip.timelineStart.cmTime) > 0, CMTimeCompare(t, clip.timelineEnd) < 0 else { throw EditError.onBoundary }
        let offset = CMTimeSubtract(t, clip.timelineStart.cmTime)
        let cutSource = CMTimeAdd(clip.start.cmTime, offset)
        var left = clip, right = clip
        right.id = UUID()
        left.end = RationalTime(cutSource); left.fadeOut = 0
        right.start = RationalTime(cutSource); right.fadeIn = 0
        right.timelineStart = RationalTime(t)
        audioClips!.replaceSubrange(i...i, with: [left, right])
        touchModified()
    }

    /// What lies under the playhead on the other layers.
    public func layersUnder(timeline t: CMTime) -> (overlays: [UUID], audio: [UUID], subtitles: [UUID]) {
        (overlayList.filter { CMTimeCompare(t, $0.timelineStart.cmTime) > 0 && CMTimeCompare(t, $0.timelineEnd) < 0 }.map(\.id),
         audioList.filter { CMTimeCompare(t, $0.timelineStart.cmTime) > 0 && CMTimeCompare(t, $0.timelineEnd) < 0 }.map(\.id),
         resolvedSubtitles().filter { CMTimeCompare(t, $0.start) > 0 && CMTimeCompare(t, $0.end) < 0 }.map(\.id))
    }
}
