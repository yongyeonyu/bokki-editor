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

    /// What a dragged edge sticks to, with a rank for ties: a cut boundary (3) beats the start or end of a layer (1) and the
    /// timeline's own ends (0); the playhead (2) is added by the editor. Same list, same ranks, for every drag.
    public func snapCandidates(excluding id: UUID? = nil) -> [(seconds: Double, rank: Int)] {
        var points: [(seconds: Double, rank: Int)] = [(0, 0), (extendedDuration.seconds, 0)]
        for place in placements() { points.append((place.start.seconds, 3)); points.append((place.end.seconds, 3)) }
        for overlay in overlayList where overlay.id != id { points.append((overlay.timelineStart.seconds, 1)); points.append((overlay.timelineEnd.seconds, 1)) }
        for clip in audioList where clip.id != id { points.append((clip.timelineStart.seconds, 1)); points.append((clip.timelineEnd.seconds, 1)) }
        for subtitle in resolvedSubtitles() where subtitle.id != id { points.append((subtitle.start.seconds, 1)); points.append((subtitle.end.seconds, 1)) }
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
        Self.parseSRTCues(text).compactMap { cue in
            let start = timelineTime(forSRT: CMTime(seconds: cue.start, preferredTimescale: 600))
            let end = timelineTime(forSRT: CMTime(seconds: cue.end, preferredTimescale: 600))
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
            if let prev = resolvedSubtitles().last(where: { $0.id != id && CMTimeCompare($0.end, startTime) <= 0 }) { moved = max(moved, prev.end.seconds - startTime.seconds) }
            let newStart = CMTime(seconds: startTime.seconds + moved, preferredTimescale: 600)
            guard !subtitleOverlaps(CMTimeRange(start: newStart, duration: CMTime(seconds: length - moved, preferredTimescale: 600)), excluding: id) else { throw EditError.laneFull }
            segment.start = RationalTime(newStart)
            segment.end = RationalTime(CMTime(seconds: newStart.seconds + length - moved, preferredTimescale: 600))
            subtitles![i] = anchored(segment, at: newStart)
        case .end:
            var newLength = max(length + delta, minimum)
            let endTime = startTime.seconds + length
            if let next = resolvedSubtitles().first(where: { $0.id != id && CMTimeCompare($0.start, CMTime(seconds: endTime, preferredTimescale: 600)) >= 0 }) { newLength = min(newLength, next.start.seconds - startTime.seconds) }
            newLength = max(newLength, minimum)
            guard !subtitleOverlaps(CMTimeRange(start: startTime, duration: CMTime(seconds: newLength, preferredTimescale: 600)), excluding: id) else { throw EditError.laneFull }
            segment.start = RationalTime(startTime)
            segment.end = RationalTime(CMTime(seconds: startTime.seconds + newLength, preferredTimescale: 600))
            subtitles![i] = segment
        }
        touchModified()
    }

    /// Splits a subtitle in two at `t` (the same text in both; the person edits them afterwards).
    public mutating func splitSubtitle(id: UUID, atTimeline t: CMTime) throws {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }), let resolved = resolvedSubtitles().first(where: { $0.id == id }) else { throw EditError.cutNotFound }
        guard CMTimeCompare(t, resolved.start) > 0, CMTimeCompare(t, resolved.end) < 0 else { throw EditError.onBoundary }
        var left = subtitles![i], right = subtitles![i]
        right.id = UUID()
        left.start = RationalTime(resolved.start); left.end = RationalTime(t)
        right.start = RationalTime(t); right.end = RationalTime(resolved.end)
        left = anchored(left, at: resolved.start)
        right = anchored(right, at: t)
        subtitles!.replaceSubrange(i...i, with: [left, right])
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
