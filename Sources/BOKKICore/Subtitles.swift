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

    /// Reads SubRip text: (start, end, text) in seconds.
    public static func parseSRT(_ text: String) -> [(start: Double, end: Double, text: String)] {
        func seconds(_ s: Substring) -> Double? {
            let parts = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
            guard parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2]) else { return nil }
            return h * 3600 + m * 60 + sec
        }
        var result: [(Double, Double, String)] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let at = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[at].components(separatedBy: "-->")
            guard times.count == 2, let a = seconds(Substring(times[0])), let b = seconds(Substring(times[1].split(separator: " ").first ?? "")), b > a else { continue }
            let body = lines[(at + 1)...].joined(separator: "\n")
            if !body.isEmpty { result.append((a, b, body)) }
        }
        return result
    }

    /// Puts the subtitles of an SRT file on the timeline at the times in the file. Ones that overlap another subtitle are skipped.
    /// Returns (added, skipped).
    public mutating func importSRT(_ text: String) -> (added: Int, skipped: Int) {
        var added = 0, skipped = 0
        for cue in Self.parseSRT(text) {
            let start = CMTime(seconds: cue.start, preferredTimescale: 600), length = CMTime(seconds: cue.end - cue.start, preferredTimescale: 600)
            if (try? addSubtitle(text: cue.text, atTimeline: start, length: length)) != nil { added += 1 } else { skipped += 1 }
        }
        return (added, skipped)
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
