import CoreMedia
import Foundation

/// A piece of sound on the audio track: the sound of one of the project's videos (the same video can be used again, or its sound
/// detached from a cut) or a music file that the app keeps in its own folder. It sits at an absolute time of the full timeline and
/// is mixed over the video's own sound when the edit is exported.
public struct AudioClip: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// A video of `EditProject.clips` whose sound is used, or nil for a music file.
    public var clipID: UUID?
    /// A music file, by the name it has in the app's audio folder (nil when `clipID` is set).
    public var fileName: String?
    public var displayName: String
    /// The range of the source sound that plays.
    public var start: RationalTime
    public var end: RationalTime
    public var timelineStart: RationalTime
    public var volume: Double
    public var fadeIn: Double
    public var fadeOut: Double
    /// Which sound lane it is on: 0, 1 or 2 (`EditProject.audioLanes`).
    public var lane: Int
    /// What the sound is for. nil in projects saved before version 7: see `resolvedKind`.
    public var kind: Kind?
    public var duckUnderCaptions: Bool?
    /// Keys of the saved sound this build does not know, written back unchanged.
    public var extra: [String: ProjectJSON]?

    public enum Kind: String, Codable, Sendable {
        /// A music bed, usually long.
        case music
        /// A short sound effect placed at a moment.
        case effect
        /// The sound of one of the project's videos.
        case videoSound
    }

    /// The kind, worked out for sounds saved without one: a video's sound, or else music.
    public var resolvedKind: Kind { kind ?? (clipID != nil ? .videoSound : .music) }

    public init(id: UUID = UUID(), clipID: UUID? = nil, fileName: String? = nil, displayName: String, start: RationalTime, end: RationalTime,
                timelineStart: RationalTime, volume: Double = 1, fadeIn: Double = 0, fadeOut: Double = 0, lane: Int = 0, kind: Kind? = nil) {
        self.id = id; self.clipID = clipID; self.fileName = fileName; self.displayName = displayName
        self.start = start; self.end = end; self.timelineStart = timelineStart
        self.volume = volume; self.fadeIn = fadeIn; self.fadeOut = fadeOut; self.lane = lane; self.kind = kind
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, clipID, fileName, displayName, start, end, timelineStart, volume, fadeIn, fadeOut, lane, kind, duckUnderCaptions }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        clipID = try c.decodeIfPresent(UUID.self, forKey: .clipID)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        displayName = try c.decode(String.self, forKey: .displayName)
        start = try c.decode(RationalTime.self, forKey: .start); end = try c.decode(RationalTime.self, forKey: .end)
        timelineStart = try c.decode(RationalTime.self, forKey: .timelineStart)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        lane = try c.decodeIfPresent(Int.self, forKey: .lane) ?? 0
        duckUnderCaptions = try c.decodeIfPresent(Bool.self, forKey: .duckUnderCaptions)
        kind = try? c.decodeIfPresent(Kind.self, forKey: .kind)
        var kept = UnknownKeys.read(from: decoder, known: CodingKeys.allCases.map(\.stringValue)) ?? [:]
        if kind == nil, let raw = UnknownKeys.raw("kind", from: decoder), raw != .null { kept["kind"] = raw }   // a kind a newer build added
        extra = kept.isEmpty ? nil : kept
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(clipID, forKey: .clipID)
        try c.encodeIfPresent(fileName, forKey: .fileName)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(start, forKey: .start); try c.encode(end, forKey: .end)
        try c.encode(timelineStart, forKey: .timelineStart)
        try c.encode(volume, forKey: .volume)
        try c.encode(fadeIn, forKey: .fadeIn)
        try c.encode(fadeOut, forKey: .fadeOut)
        try c.encode(lane, forKey: .lane)
        try c.encodeIfPresent(duckUnderCaptions, forKey: .duckUnderCaptions)
        try c.encodeIfPresent(kind, forKey: .kind)
        try UnknownKeys.write(extra, to: encoder, skipping: kind != nil ? ["kind"] : [])
    }

    public var range: CMTimeRange { CMTimeRange(start: timelineStart.cmTime, duration: duration) }

    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
    public var timelineEnd: CMTime { CMTimeAdd(timelineStart.cmTime, duration) }
}

/// A sound layer of the output as the plan carries it: where it plays, how loud, with which fades. Several can lie over one another.
public struct AudioSegment: Codable, Hashable, Sendable {
    public var speechEnvelope: [FadePoint]?
    public var source: SourceRef
    public var start: RationalTime
    public var end: RationalTime
    public var outputStart: RationalTime
    public var volume: Double
    public var fadeIn: Double
    public var fadeOut: Double

    public init(source: SourceRef, start: RationalTime, end: RationalTime, outputStart: RationalTime, volume: Double = 1, fadeIn: Double = 0, fadeOut: Double = 0) {
        self.source = source; self.start = start; self.end = end; self.outputStart = outputStart
        self.volume = volume; self.fadeIn = fadeIn; self.fadeOut = fadeOut
    }

    public var range: CMTimeRange { CMTimeRange(start: start.cmTime, end: end.cmTime) }
    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
    public var outputEnd: CMTime { CMTimeAdd(outputStart.cmTime, duration) }
}

extension EditProject {
    public var audioList: [AudioClip] { audioClips ?? [] }

    @discardableResult
    public mutating func addAudio(_ clip: AudioClip) throws -> UUID {
        var clip = clip
        guard let lane = freeAudioLane(for: clip.range, excluding: nil, preferred: 0) else { throw EditError.laneFull }
        clip.lane = lane
        audioClips = audioList + [clip]
        touchModified()
        return clip.id
    }

    /// A sound lane (0 ..< `audioLanes`) where `range` does not overlap another sound, `preferred` first; nil when both are taken there.
    public func freeAudioLane(for range: CMTimeRange, excluding id: UUID?, preferred: Int?) -> Int? {
        let order = ([preferred].compactMap { $0 } + Array(0..<Self.audioLanes)).filter { $0 >= 0 && $0 < Self.audioLanes }
        for lane in order {
            let taken = audioList.contains { $0.id != id && $0.lane == lane && CMTimeCompare($0.timelineStart.cmTime, range.end) < 0 && CMTimeCompare(range.start, $0.timelineEnd) < 0 }
            if !taken { return lane }
        }
        return nil
    }

    /// Puts the sound of a video of the project on the audio track from timeline position `t`.
    @discardableResult
    public mutating func addVideoSound(clip: ClipRef, atTimeline t: CMTime, range: CMTimeRange? = nil) throws -> UUID {
        let span = range ?? CMTimeRange(start: .zero, duration: clip.duration.cmTime)
        if !clips.contains(where: { $0.id == clip.id }) { clips.append(clip) }
        return try addAudio(AudioClip(clipID: clip.id, displayName: clip.filename, start: RationalTime(span.start), end: RationalTime(span.end),
                                  timelineStart: RationalTime(CMTimeMaximum(t, .zero))))
    }

    /// Takes the sound off a cut: it becomes an audio clip at the cut's place on the timeline and the cut is muted.
    @discardableResult
    public mutating func detachSound(cutID: UUID) throws -> UUID {
        guard let index = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        guard let clip = clip(cuts[index].clipID) else { throw EditError.cutNotFound }
        let cut = cuts[index]
        let id = try addAudio(AudioClip(clipID: clip.id, displayName: clip.filename, start: cut.start, end: cut.end,
                                        timelineStart: RationalTime(timelineStart(ofCutAt: index)), volume: cut.volume))
        cuts[index].isMuted = true
        touchModified()
        return id
    }

    public mutating func setAudioLook(audioID: UUID, volume: Double, fadeIn: Double, fadeOut: Double) throws {
        guard let i = audioList.firstIndex(where: { $0.id == audioID }) else { throw EditError.cutNotFound }
        audioClips![i].volume = min(max(volume, Cut.volumeRange.lowerBound), Cut.volumeRange.upperBound)
        let limit = audioClips![i].duration.seconds / 2
        audioClips![i].fadeIn = min(max(fadeIn, 0), min(Cut.fadeRange.upperBound, limit))
        audioClips![i].fadeOut = min(max(fadeOut, 0), min(Cut.fadeRange.upperBound, limit))
        touchModified()
    }

    public mutating func moveAudio(audioID: UUID, toTimeline t: CMTime) throws {
        guard let i = audioList.firstIndex(where: { $0.id == audioID }) else { throw EditError.cutNotFound }
        let at = CMTimeMaximum(t, .zero)
        guard let lane = freeAudioLane(for: CMTimeRange(start: at, duration: audioClips![i].duration), excluding: audioID, preferred: audioClips![i].lane) else { throw EditError.laneFull }
        audioClips![i].timelineStart = RationalTime(at)
        audioClips![i].lane = lane
        touchModified()
    }

    /// Swaps two sounds on the same lane in time, the way `swapSubtitles` does: each takes the other's place in the order,
    /// the earlier one's start and the later one's end stay put. Only neighbours trade places.
    public mutating func swapAudio(_ a: UUID, _ b: UUID) throws {
        guard a != b, let ia = audioList.firstIndex(where: { $0.id == a }), let ib = audioList.firstIndex(where: { $0.id == b }) else { throw EditError.cutNotFound }
        guard audioClips![ia].lane == audioClips![ib].lane else { throw EditError.laneFull }
        let (iFirst, iSecond) = CMTimeCompare(audioClips![ia].timelineStart.cmTime, audioClips![ib].timelineStart.cmTime) <= 0 ? (ia, ib) : (ib, ia)
        let first = audioClips![iFirst], second = audioClips![iSecond]
        let firstEnd = CMTimeAdd(first.timelineStart.cmTime, first.duration), secondEnd = CMTimeAdd(second.timelineStart.cmTime, second.duration)
        guard !audioList.contains(where: { $0.id != a && $0.id != b && $0.lane == first.lane
            && CMTimeCompare($0.timelineStart.cmTime, firstEnd) >= 0 && CMTimeCompare(CMTimeAdd($0.timelineStart.cmTime, $0.duration), second.timelineStart.cmTime) <= 0 }) else { throw EditError.laneFull }
        audioClips![iSecond].timelineStart = first.timelineStart
        audioClips![iFirst].timelineStart = RationalTime(CMTimeSubtract(secondEnd, first.duration))
        touchModified()
    }

    /// Trims the sound from either side; what stays keeps its place on the timeline.
    public mutating func trimAudioEdge(audioID: UUID, edge: Edge, bySeconds delta: Double, sourceDuration: CMTime) throws {
        guard let i = audioList.firstIndex(where: { $0.id == audioID }) else { throw EditError.cutNotFound }
        let minimum = 0.1
        var clip = audioClips![i]
        switch edge {
        case .start:
            let newStart = min(max(clip.start.seconds + delta, clip.start.seconds - clip.timelineStart.seconds, 0), clip.end.seconds - minimum)
            let moved = newStart - clip.start.seconds
            clip.start = RationalTime(CMTime(seconds: newStart, preferredTimescale: 600))
            clip.timelineStart = RationalTime(CMTimeMaximum(CMTime(seconds: clip.timelineStart.seconds + moved, preferredTimescale: 600), .zero))
        case .end:
            let newEnd = min(max(clip.end.seconds + delta, clip.start.seconds + minimum), sourceDuration.seconds)
            clip.end = RationalTime(CMTime(seconds: newEnd, preferredTimescale: 600))
        }
        guard let lane = freeAudioLane(for: clip.range, excluding: audioID, preferred: clip.lane) else { throw EditError.laneFull }
        clip.lane = lane
        audioClips![i] = clip
        touchModified()
    }

    public mutating func removeAudio(audioID: UUID) throws {
        guard audioList.contains(where: { $0.id == audioID }) else { throw EditError.cutNotFound }
        audioClips = audioList.filter { $0.id != audioID }
        if audioClips?.isEmpty == true { audioClips = nil }
        touchModified()
    }

    /// Where an audio clip plays in the OUTPUT (the base closes up over deleted cuts).
    public func outputStart(of audio: AudioClip) -> CMTime { keptTime(forTimeline: audio.timelineStart.cmTime) }
}

extension EditProject {
    /// Subtitles supply dialogue timing. Do not open a microphone or send sound to a service.
    public func dialogueGain(for clip: AudioClip, timeline: CMTimeRange, fadeIn: Double, fadeOut: Double) -> [FadePoint]? {
        guard clip.duckUnderCaptions == true, clip.resolvedKind == .music else { return nil }
        let length = timeline.duration.seconds
        var spans = [(Double, Double)]()
        for cue in resolvedSubtitles() where !cue.segment.isGap && !cue.segment.text.isEmpty {
            let a = (cue.start - timeline.start).seconds
            let b = (cue.end - timeline.start).seconds
            guard b > 0, a < length, b > a else { continue }
            if let last = spans.last, a - last.1 <= 0.45 {
                spans[spans.count - 1].1 = max(last.1, b)
            } else { spans.append((a, b)) }
        }
        guard !spans.isEmpty else { return nil }
        let base = FadeEnvelope.points(fadeIn: fadeIn, fadeOut: fadeOut, duration: length)
        var keys = Set(base.map(\.time))
        for (a, b) in spans {
            for time in [a - 0.15, a, b, b + 0.3] where time > 0 && time < length { keys.insert(time) }
        }
        var index = 0
        return keys.sorted().map { t in
            while index < spans.count - 1 && t >= spans[index].1 + 0.3 { index += 1 }
            let (a, b) = spans[index]
            let relief = min(1, max(0, max((a - t) / 0.15, (t - b) / 0.30)))
            return FadePoint(time: t, gain: (0.28 + 0.72 * relief) * FadeEnvelope.gain(base, at: t))
        }
    }
}
