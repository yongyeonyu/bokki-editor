import AVFoundation

extension Date {
    /// Rounded to whole milliseconds, the precision the project JSON stores, so save/load is lossless.
    var millisecondRounded: Date { Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000) }
}

/// A video taken from the Photos library. Only identifiers and facts needed to find it again are stored;
/// the original is never modified.
public struct ClipRef: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// `PHAsset.localIdentifier`.
    public var assetIdentifier: String
    public var filename: String
    public var creationDate: Date?
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// End of the video track (see `FrameGrid.end`).
    public var duration: RationalTime
    /// Fingerprint fields (all optional so projects saved before they existed still load). They let the app
    /// find the same video again when its `assetIdentifier` changed (device restore) or notice that the
    /// video was edited in Photos after this project was made.
    public var modificationDate: Date?
    public var fileSize: Int64?
    public var photoLook: BokkiCapture.PhotoLook?

    public init(id: UUID = UUID(), assetIdentifier: String, filename: String, creationDate: Date?, pixelWidth: Int, pixelHeight: Int,
                duration: RationalTime, modificationDate: Date? = nil, fileSize: Int64? = nil) {
        self.id = id
        self.assetIdentifier = assetIdentifier
        self.filename = filename
        self.creationDate = creationDate?.millisecondRounded
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        self.modificationDate = modificationDate?.millisecondRounded
        self.fileSize = fileSize
    }

    /// Whether a library item looks like the video this clip was made from (identifier-independent).
    public func looksLike(creationDate other: Date?, pixelWidth w: Int, pixelHeight h: Int, duration seconds: Double) -> Bool {
        guard pixelWidth == w, pixelHeight == h else { return false }
        if let a = creationDate, let b = other, abs(a.timeIntervalSince(b)) > 1 { return false }
        return abs(duration.seconds - seconds) < 0.5
    }

    /// True when the video changed (for example edited in Photos) since the project captured it.
    public func isModified(since current: Date?) -> Bool {
        guard let saved = modificationDate, let now = current else { return false }
        return abs(saved.timeIntervalSince(now)) > 1
    }
}

/// One piece of one clip: [start, end) on the clip's own timeline. Deleted cuts stay in the project
/// (shown dimmed, skipped on playback and export) so they can be restored.
/// `speed`, `volume` and `isMuted` change how the piece plays; anything other than 1x / unchanged sound
/// cannot be copied and is re-encoded on export.
public struct Cut: Codable, Hashable, Identifiable, Sendable {
    public static let speedRange = 0.25...16.0
    public static let volumeRange = 0.0...2.0
    /// Length of a sound fade in or out at the ends of a cut.
    public static let fadeRange = 0.0...3.0
    /// Length of a cross-dissolve at a cut boundary.
    public static let transitionRange = 0.1...1.0

    public var id: UUID
    public var clipID: UUID
    public var start: RationalTime
    public var end: RationalTime
    public var isDeleted: Bool
    public var speed: Double
    public var volume: Double
    public var isMuted: Bool
    /// Cross-dissolve into the next KEPT cut, in seconds (`transitionRange`); nil is a hard cut. Deleted cuts between
    /// the two are the "gap" the dissolve bridges.
    public var transitionOut: Double?
    /// The look of that transition (nil: a dissolve).
    public var transitionStyle: TransitionStyle?
    /// Sound fade in at the start and out at the end of the cut, in seconds (`fadeRange`); 0 is none. Only the sound is
    /// re-encoded for it; the picture stays a copy.
    public var fadeIn: Double
    public var fadeOut: Double
    /// The track the cut sits on (nil: the default video track). Version 6.
    public var trackID: UUID?
    /// An empty stretch (black picture, silence) between the previous cut of its track and this one, in timeline time. nil or zero:
    /// the cut follows the previous one directly, as in every project saved before gaps existed. The gap belongs to the cut it
    /// precedes, so trimming, speeding up or deleting the cuts before it never changes its length. Version 6.
    public var gapBefore: RationalTime?
    /// Curve speed (no version change: an older build reads the pieces as plain cuts): a curve is kept as a run of short constant-speed pieces, one after the other in the same
    /// footage, that share this id and the curve they were made from. Export and time mapping treat them as ordinary
    /// cuts; the editor draws, selects and edits the run as one piece. nil: a plain cut.
    public var speedGroup: UUID?
    public var speedCurve: [SpeedPoint]?
    /// Played as a timelapse (one picture every interval, at its own frame rate), silent; nil: an ordinary cut.
    public var timelapse: Timelapse?
    /// What is applied to the cut beyond the fields above (a colour look; later, whatever a merged feature adds). nil: nothing.
    /// Version 7.
    public var effects: [CutEffect]?
    /// nil inherits the original source setting. Identity explicitly clears a legacy adjustment.
    public var frameAdjust: ClipAdjust?
    public var frameFill: Bool?
    /// Keys of the saved cut this build does not know, and values of known keys it could not read (a transition style or a
    /// timelapse written by a newer build). They are written back unchanged.
    public var extra: [String: ProjectJSON]?

    /// The colour look of the cut (nil: none). Setting it replaces the look effect and leaves the other effects alone.
    public var look: CutLook? {
        get { effects?.look }
        set {
            var list = (effects ?? []).filter { $0.kind != CutEffect.lookKind }
            if let newValue, newValue.intensity > 0 { list.append(CutEffect(kind: CutEffect.lookKind, params: newValue.params)) }
            effects = list.isEmpty ? nil : list
        }
    }

    public init(id: UUID = UUID(), clipID: UUID, start: RationalTime, end: RationalTime, isDeleted: Bool = false,
                speed: Double = 1, volume: Double = 1, isMuted: Bool = false, transitionOut: Double? = nil, fadeIn: Double = 0, fadeOut: Double = 0,
                trackID: UUID? = nil, gapBefore: RationalTime? = nil) {
        self.id = id
        self.clipID = clipID
        self.start = start
        self.end = end
        self.isDeleted = isDeleted
        self.speed = speed
        self.volume = volume
        self.isMuted = isMuted
        self.transitionOut = transitionOut
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.trackID = trackID
        self.gapBefore = gapBefore
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, clipID, start, end, isDeleted, speed, volume, isMuted, transitionOut, transitionStyle, fadeIn, fadeOut, trackID, gapBefore, speedGroup, speedCurve, timelapse, effects, frameAdjust, frameFill }

    // Projects saved before speed/volume existed have no such keys: they decode as 1x, full volume, not muted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        clipID = try c.decode(UUID.self, forKey: .clipID)
        start = try c.decode(RationalTime.self, forKey: .start)
        end = try c.decode(RationalTime.self, forKey: .end)
        isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        guard speed > 0, (speed * 1000).rounded() <= Double(Int32.max) else {
            throw DecodingError.dataCorruptedError(forKey: .speed, in: c, debugDescription: "Invalid playback speed")
        }
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        transitionOut = try c.decodeIfPresent(Double.self, forKey: .transitionOut)
        transitionStyle = try? c.decodeIfPresent(TransitionStyle.self, forKey: .transitionStyle)
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        trackID = try c.decodeIfPresent(UUID.self, forKey: .trackID)
        gapBefore = try c.decodeIfPresent(RationalTime.self, forKey: .gapBefore)
        speedGroup = try c.decodeIfPresent(UUID.self, forKey: .speedGroup)
        speedCurve = try c.decodeIfPresent([SpeedPoint].self, forKey: .speedCurve)
        timelapse = try? c.decodeIfPresent(Timelapse.self, forKey: .timelapse)
        if let lapse = timelapse, !lapse.hasValidTiming {
            throw DecodingError.dataCorruptedError(forKey: .timelapse, in: c, debugDescription: "Invalid timelapse interval or rate")
        }
        frameAdjust = try c.decodeIfPresent(ClipAdjust.self, forKey: .frameAdjust)
        frameFill = try c.decodeIfPresent(Bool.self, forKey: .frameFill)
        effects = try c.decodeIfPresent([CutEffect].self, forKey: .effects)
        var kept = UnknownKeys.read(from: decoder, known: CodingKeys.allCases.map(\.stringValue)) ?? [:]
        // a value of a known key that this build cannot read (a transition a newer build added) is kept too: the cut plays
        // as a hard cut here and the file still says what it was
        if transitionStyle == nil, let raw = UnknownKeys.raw("transitionStyle", from: decoder), raw != .null { kept["transitionStyle"] = raw }
        if timelapse == nil, let raw = UnknownKeys.raw("timelapse", from: decoder), raw != .null { kept["timelapse"] = raw }
        extra = kept.isEmpty ? nil : kept
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(clipID, forKey: .clipID)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(isDeleted, forKey: .isDeleted)
        try c.encode(speed, forKey: .speed)
        try c.encode(volume, forKey: .volume)
        try c.encode(isMuted, forKey: .isMuted)
        try c.encodeIfPresent(transitionOut, forKey: .transitionOut)
        try c.encodeIfPresent(transitionStyle, forKey: .transitionStyle)
        try c.encode(fadeIn, forKey: .fadeIn)
        try c.encode(fadeOut, forKey: .fadeOut)
        try c.encodeIfPresent(trackID, forKey: .trackID)
        try c.encodeIfPresent(gapBefore, forKey: .gapBefore)
        try c.encodeIfPresent(speedGroup, forKey: .speedGroup)
        try c.encodeIfPresent(speedCurve, forKey: .speedCurve)
        try c.encodeIfPresent(timelapse, forKey: .timelapse)
        try c.encodeIfPresent(frameAdjust, forKey: .frameAdjust)
        try c.encodeIfPresent(frameFill, forKey: .frameFill)
        try c.encodeIfPresent(effects, forKey: .effects)
        // a kept value gives way to one set in this build
        var skip: Set<String> = []
        if transitionStyle != nil { skip.insert("transitionStyle") }
        if timelapse != nil { skip.insert("timelapse") }
        try UnknownKeys.write(extra, to: encoder, skipping: skip)
    }

    /// Length of the piece in the SOURCE clip.
    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }

    private var speedPermille: Int32 { Int32(max(1, (speed * 1000).rounded())) }

    /// Length of the piece on the TIMELINE (shorter when sped up, longer when slowed down).
    public var timelineDuration: CMTime {
        if let timelapse { return timelapse.timelineDuration(sourceDuration: duration) }
        return speed == 1 ? duration : retimedLength(duration, speed: speed)
    }

    /// Source time that corresponds to `offset` on the timeline, measured from the piece's start.
    public func sourceOffset(forTimelineOffset offset: CMTime) -> CMTime {
        if let timelapse { return CMTimeMinimum(timelapse.sourceOffset(forTimelineOffset: offset), duration) }
        return speed == 1 ? offset : CMTimeMultiplyByRatio(offset, multiplier: speedPermille, divisor: 1000)
    }

    public func timelineOffset(forSourceOffset offset: CMTime) -> CMTime {
        if let timelapse { return CMTimeMinimum(timelapse.timelineOffset(forSourceOffset: offset), timelineDuration) }
        return speed == 1 ? offset : CMTimeMultiplyByRatio(offset, multiplier: 1000, divisor: speedPermille)
    }

    /// How many seconds of footage one second of the timeline shows.
    public var playbackRatio: Double { timelapse?.ratio ?? speed }

    /// Audio gain actually applied (0 when muted; a timelapse is always silent).
    public var effectiveVolume: Double { isMuted || timelapse != nil ? 0 : volume }

    /// True when the piece cannot be a plain copy of the source.
    public var needsRender: Bool { timelapse != nil || speed != 1 || effectiveVolume != 1 || fadeIn > 0 || fadeOut > 0 || look != nil }

    /// Pieces that may be merged back into one: same state, same settings.
    func hasSameSettings(as other: Cut) -> Bool {
        isDeleted == other.isDeleted && speed == other.speed && volume == other.volume && isMuted == other.isMuted && fadeOut == 0 && other.fadeIn == 0
            && speedGroup == other.speedGroup && speedCurve == other.speedCurve && timelapse == other.timelapse
            && frameAdjust == other.frameAdjust && frameFill == other.frameFill
            && effects == other.effects && extra == other.extra
    }
}

public struct ExportRecord: Codable, Hashable, Sendable {
    public var assetIdentifier: String
    public var date: Date
    public var verified: Bool
    public init(assetIdentifier: String, date: Date, verified: Bool) {
        self.assetIdentifier = assetIdentifier
        self.date = date
        self.verified = verified
    }
}

public enum EditError: LocalizedError {
    case cutNotFound
    case newerVersion(Int)
    case outsideTimeline
    case onBoundary
    case noKeptCuts
    case noGap
    case laneFull
    case cannotDuplicate
    public var errorDescription: String? {
        switch self {
        case .cutNotFound: tr("Cut not found.", "컷을 찾을 수 없습니다.")
        case .newerVersion(let v): tr("This project was saved by a newer version of the app (format \(v)). Update the app to open it.", "이 프로젝트는 더 새로운 버전의 앱에서 저장되었습니다 (형식 \(v)). 앱을 업데이트한 뒤 열어 주세요.")
        case .outsideTimeline: tr("That position is outside the timeline.", "타임라인 범위 밖입니다.")
        case .onBoundary: tr("Already at a cut boundary.", "이미 컷의 경계입니다.")
        case .noKeptCuts: tr("No cuts are left.", "남아 있는 컷이 없습니다.")
        case .noGap: tr("There is no empty stretch there.", "그 위치에 빈 구간이 없습니다.")
        case .laneFull: tr("There is no room there: the lanes are full (up to 3 overlays or images, 3 sounds and 1 subtitle at a time).", "그 위치에는 자리가 없습니다. 줄이 가득 찼습니다 (오버레이·이미지 3개, 소리 3개, 자막 1개까지 겹칠 수 있습니다).")
        case .cannotDuplicate: tr("A speed curve or a timelapse can't be duplicated. Split it first, or remove the curve.", "속도 곡선이나 타임랩스 컷은 복제할 수 없습니다. 먼저 나누거나 곡선을 지우세요.")
        }
    }
}

/// The app-side edit data saved as JSON. The timeline is the clips' cuts laid out end to end in
/// order, INCLUDING deleted ones, so the user sees (and can restore) everything.
/// The frame duration dissolves are measured in. The editor sets it from the footage (`ConformTarget`), so the timeline
/// shows the exact length the export renders.
public enum DissolveFrame {
    public nonisolated(unsafe) static var duration = CMTime(value: 1, timescale: 30)
}

public struct EditProject: Codable, Hashable, Identifiable, Sendable {
    /// 7: cuts carry `effects`, sounds a `kind`, and keys this build does not know are kept (`extra`).
    public static let currentVersion = 7
    /// The oldest format version whose reader can open what this build writes. A build opens any file whose
    /// `minReaderVersion` is not above its own `currentVersion`, even when the file's `version` is: from 7 on a reader keeps
    /// what it does not understand, so a newer file with only additions is safe to open and save.
    public static let writtenMinReaderVersion = 7

    public var version: Int
    public var minReaderVersion: Int?
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var clips: [ClipRef]
    public var cuts: [Cut]
    public var playhead: RationalTime?
    public var lastExport: ExportRecord?
    /// Subtitles (added in version 5); nil and empty mean the same: none.
    public var subtitles: [SubtitleSegment]?
    /// The tracks (version 6). nil means the two default ones, V1 and A1; see `effectiveTracks`.
    public var tracks: [Track]?
    /// Videos drawn over the base timeline (the second video track), absent when there are none.
    public var overlays: [OverlayClip]?
    /// Per clip: true = fill the chosen canvas (cropped), false = fit it (black bars). Absent = the output's choice.
    public var clipFills: [UUID: Bool]?
    /// Per clip: its turn, mirror and crop. Absent = shown as filmed.
    public var clipAdjusts: [UUID: ClipAdjust]?
    /// Sound on the audio track (music, a video's sound), absent when there is none.
    public var audioClips: [AudioClip]?
    /// How subtitles look (size and top/bottom), the same for all of them; nil means the default.
    public var subtitleStyle: SubtitleStyle?
    /// The frame chosen for this edit (shape, size, fit, frame rate); absent = the first video's own.
    public var output: OutputChoice?
    /// Top-level keys of the saved project this build does not know, written back unchanged.
    public var extra: [String: ProjectJSON]?

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version, minReaderVersion, id, name, createdAt, modifiedAt, clips, cuts, playhead, lastExport, subtitles, tracks, overlays, clipFills, clipAdjusts, audioClips, subtitleStyle, output
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        minReaderVersion = try c.decodeIfPresent(Int.self, forKey: .minReaderVersion)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        clips = try c.decode([ClipRef].self, forKey: .clips)
        cuts = try c.decode([Cut].self, forKey: .cuts)
        playhead = try c.decodeIfPresent(RationalTime.self, forKey: .playhead)
        lastExport = try c.decodeIfPresent(ExportRecord.self, forKey: .lastExport)
        subtitles = try c.decodeIfPresent([SubtitleSegment].self, forKey: .subtitles)
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks)
        overlays = try c.decodeIfPresent([OverlayClip].self, forKey: .overlays)
        clipFills = try c.decodeIfPresent([UUID: Bool].self, forKey: .clipFills)
        clipAdjusts = try c.decodeIfPresent([UUID: ClipAdjust].self, forKey: .clipAdjusts)
        audioClips = try c.decodeIfPresent([AudioClip].self, forKey: .audioClips)
        subtitleStyle = try c.decodeIfPresent(SubtitleStyle.self, forKey: .subtitleStyle)
        output = try c.decodeIfPresent(OutputChoice.self, forKey: .output)
        extra = UnknownKeys.read(from: decoder, known: CodingKeys.allCases.map(\.stringValue))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(minReaderVersion, forKey: .minReaderVersion)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(modifiedAt, forKey: .modifiedAt)
        try c.encode(clips, forKey: .clips)
        try c.encode(cuts, forKey: .cuts)
        try c.encodeIfPresent(playhead, forKey: .playhead)
        try c.encodeIfPresent(lastExport, forKey: .lastExport)
        try c.encodeIfPresent(subtitles, forKey: .subtitles)
        try c.encodeIfPresent(tracks, forKey: .tracks)
        try c.encodeIfPresent(overlays, forKey: .overlays)
        try c.encodeIfPresent(clipFills, forKey: .clipFills)
        try c.encodeIfPresent(clipAdjusts, forKey: .clipAdjusts)
        try c.encodeIfPresent(audioClips, forKey: .audioClips)
        try c.encodeIfPresent(subtitleStyle, forKey: .subtitleStyle)
        try c.encodeIfPresent(output, forKey: .output)
        try UnknownKeys.write(extra, to: encoder)
    }

    public init(id: UUID = UUID(), name: String, now: Date = Date()) {
        self.version = Self.currentVersion
        self.minReaderVersion = Self.writtenMinReaderVersion
        self.id = id
        self.name = name
        self.createdAt = now.millisecondRounded
        self.modifiedAt = now.millisecondRounded
        self.clips = []
        self.cuts = []
    }

    // MARK: - JSON

    // ISO 8601 with milliseconds: the default `.iso8601` drops sub-second precision, so a project would
    // change slightly every time it is saved and loaded.
    static func formatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    public static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer(); try c.encode(formatter().string(from: date))
        }
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    public static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = formatter().date(from: text) { return date }
            let plain = ISO8601DateFormatter()   // also accept dates written without fractions
            if let date = plain.date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid date format: \(text)"))
        }
        return d
    }

    public func jsonData() throws -> Data { try Self.makeEncoder().encode(self) }

    /// Decodes a saved project. Files from newer app versions are refused with a clear error rather than
    /// silently dropping fields; older formats go through `migrate` (add a step there whenever the format changes).
    public static func decode(_ data: Data) throws -> EditProject {
        struct Header: Decodable { var version: Int?; var minReaderVersion: Int? }
        let header = try? JSONDecoder().decode(Header.self, from: data)
        let version = header?.version ?? 1
        // a newer file is opened when it says this reader is new enough for it (its additions are kept, see `extra`)
        guard (header?.minReaderVersion ?? version) <= currentVersion else { throw EditError.newerVersion(version) }
        var project = try makeDecoder().decode(EditProject.self, from: data)
        migrate(&project, from: version)
        // a cut that ends before it starts (a damaged file) is dropped: nothing else can use it, and it used to crash the timeline
        project.cuts.removeAll { $0.end.cmTime < $0.start.cmTime }
        return project
    }

    /// Upgrade steps, oldest first. 1 -> 2 only added optional cut fields (speed, volume, isMuted), 2 -> 3 the optional
    /// transitionOut, 4 -> 5 the optional subtitle list, 5 -> 6 the optional tracks, gaps and overlays; all decode with defaults. The bump keeps older apps from opening a file whose transitions they would drop.
    /// 6 -> 7 added the optional cut effects, sound kinds and kept unknown keys; nothing to rewrite. A file from a NEWER
    /// version keeps its own version and reader floor: this build only added to it.
    static func migrate(_ project: inout EditProject, from version: Int) {
        if version < Self.currentVersion {
            project.version = Self.currentVersion
            project.minReaderVersion = Self.writtenMinReaderVersion
        }
    }

    // MARK: - Clips

    /// Appends a clip with one full-length cut.
    public mutating func addClip(_ clip: ClipRef) {
        clips.append(clip)
        cuts.append(Cut(clipID: clip.id, start: RationalTime(value: 0, timescale: clip.duration.timescale), end: clip.duration))
        touch()
    }

    /// Every clip back to one full-length cut: no splits, deletions, speed, volume or dissolves. The clips stay.
    public mutating func resetToOriginal() {
        // a video that is only used as an overlay does not become a base cut
        let overlayOnly = Set(overlayList.map(\.clipID) + audioList.compactMap(\.clipID)).subtracting(cuts.map(\.clipID))
        cuts = clips.filter { !overlayOnly.contains($0.id) }.map { Cut(clipID: $0.id, start: RationalTime(value: 0, timescale: $0.duration.timescale), end: $0.duration) }
        touch()
    }

    public mutating func removeClip(_ id: UUID) {
        clips.removeAll { $0.id == id }
        cuts.removeAll { $0.clipID == id }
        overlays = overlayList.filter { $0.clipID != id }
        if overlays?.isEmpty == true { overlays = nil }
        audioClips = audioList.filter { $0.clipID != id }
        if audioClips?.isEmpty == true { audioClips = nil }
        touch()
    }

    public func clip(_ id: UUID) -> ClipRef? { clips.first { $0.id == id } }

    // MARK: - Timeline geometry

    /// Total length of the timeline (deleted cuts included). A dissolve takes its length out: the next kept cut starts
    /// that much earlier, so the two cuts overlap for the dissolve's length.
    public var timelineDuration: CMTime { hasExplicitPlacement ? placedDuration : timelineStart(ofCutAt: cuts.count) }

    /// Length that will be played/exported (deleted cuts excluded), with the dissolves taken out.
    public var keptDuration: CMTime {
        if hasExplicitPlacement {
            let index = DeletedTimeIndex(self, placements: placements())
            return index.keptTime(index.duration)
        }
        let kept = cuts.indices.filter { !cuts[$0].isDeleted }.reduce(CMTime.zero) { CMTimeAdd($0, cuts[$1].timelineDuration) }
        return cuts.indices.reduce(kept) { CMTimeSubtract($0, dissolveLength(afterCutAt: $1)) }
    }

    public var hasKeptCuts: Bool { cuts.contains { !$0.isDeleted } }

    /// The length of the dissolve after a cut, as it is rendered: the requested length, at most half of each cut.
    /// Zero when no dissolve sits after the cut.
    public func dissolveLength(afterCutAt index: Int) -> CMTime {
        guard let seconds = cuts.indices.contains(index) ? cuts[index].transitionOut : nil,
              canDissolve(afterCutAt: index), let next = nextKeptIndex(after: index) else { return .zero }
        let limit = min(seconds, cuts[index].timelineDuration.seconds / 2, cuts[next].timelineDuration.seconds / 2)
        // whole output frames, exactly as the export renders them (see DissolveFrame)
        let frame = DissolveFrame.duration
        let frames = (limit / frame.seconds).rounded()
        return CMTime(value: CMTimeValue(frames) * frame.value, timescale: frame.timescale)
    }

    /// Where a cut starts on the timeline: the cuts before it, less the dissolves that overlap into it.
    public func timelineStart(ofCutAt index: Int) -> CMTime {
        if hasExplicitPlacement { return index >= cuts.count ? placedDuration : placements()[index].start }
        var start = cuts.prefix(index).reduce(CMTime.zero) { CMTimeAdd($0, $1.timelineDuration) }
        for i in cuts.indices.prefix(index) where cuts[i].transitionOut != nil && !cuts[i].isDeleted {
            if let next = nextKeptIndex(after: i), next <= index {
                start = CMTimeSubtract(start, dissolveLength(afterCutAt: i))
            }
        }
        return start
    }

    public func timelineRange(ofCutAt index: Int) -> CMTimeRange {
        CMTimeRange(start: timelineStart(ofCutAt: index), duration: cuts[index].timelineDuration)
    }

    /// Where every cut starts on the timeline, in one pass: the same values `timelineStart(ofCutAt:)` gives one at a time.
    public func timelineStarts() -> [CMTime] {
        if hasExplicitPlacement {
            let places = placements()
            return cuts.indices.map { places[$0].start }
        }
        // a dissolve takes its length out of the cut that follows it (from that cut on)
        var overlapAt = [CMTime](repeating: .zero, count: cuts.count + 1)
        for j in cuts.indices where cuts[j].transitionOut != nil && !cuts[j].isDeleted {
            if let next = nextKeptIndex(after: j) { overlapAt[next] = CMTimeAdd(overlapAt[next], dissolveLength(afterCutAt: j)) }
        }
        var starts: [CMTime] = []
        var sum = CMTime.zero, overlap = CMTime.zero
        for i in cuts.indices {
            overlap = CMTimeAdd(overlap, overlapAt[i])
            starts.append(CMTimeSubtract(sum, overlap))
            sum = CMTimeAdd(sum, cuts[i].timelineDuration)
        }
        return starts
    }

    /// The cut under a timeline position and the source-clip time there. A position in a dissolve's overlap belongs to
    /// the cut that starts there (the last instant maps to the final cut).
    public func location(atTimeline t: CMTime) -> (index: Int, sourceTime: CMTime)? {
        TimelineIndex(self).location(atTimeline: t)
    }

    /// Immutable snapshot for repeated playhead queries. Rebuild after edits, including undo.
    public struct TimelineIndex: Sendable {
        private let project: EditProject
        private let starts: [CMTime]
        private let ordered: Bool
        private let explicit: Bool
        private let duration: CMTime

        public init(_ project: EditProject) {
            self.project = project
            explicit = project.hasExplicitPlacement
            let times = project.timelineStarts()
            starts = times
            ordered = zip(times, times.dropFirst()).allSatisfy { $0 <= $1 }
            duration = project.timelineDuration
        }

        public func location(atTimeline t: CMTime) -> (index: Int, sourceTime: CMTime)? {
            if explicit { return project.genericLocation(atTimeline: t) }
            guard t >= .zero, t <= duration, !starts.isEmpty else { return nil }
            let index: Int
            if ordered {
                var lo = 0, hi = starts.count
                while lo < hi {
                    let mid = lo + (hi - lo) / 2
                    if starts[mid] <= t { lo = mid + 1 } else { hi = mid }
                }
                guard lo > 0 else { return nil }
                index = lo - 1
            } else {
                // A dissolve may pull a kept cut before the start of a very short deleted piece.
                guard let found = starts.lastIndex(where: { $0 <= t }) else { return nil }
                index = found
            }
            let cut = project.cuts[index]
            return (index, cut.start.cmTime + cut.sourceOffset(forTimelineOffset: t - starts[index]))
        }

        public func timelineTime(cutIndex: Int, sourceTime: CMTime) -> CMTime {
            let cut = project.cuts[cutIndex]
            return starts[cutIndex] + cut.timelineOffset(forSourceOffset: sourceTime - cut.start.cmTime)
        }
    }

    /// Timeline position of a source time inside a given cut.
    public func timelineTime(cutIndex: Int, sourceTime: CMTime) -> CMTime {
        CMTimeAdd(timelineStart(ofCutAt: cutIndex), cuts[cutIndex].timelineOffset(forSourceOffset: CMTimeSubtract(sourceTime, cuts[cutIndex].start.cmTime)))
    }

    // MARK: - Editing

    /// Splits the cut under timeline position `t`. `snap` receives (clip, source time) and returns the
    /// nearest frame boundary of that clip (pass `FrameGrid.nearest`); the split lands exactly there.
    @discardableResult
    public mutating func split(atTimeline t: CMTime, snap: (ClipRef, CMTime) -> CMTime) throws -> (left: UUID, right: UUID) {
        guard let loc = location(atTimeline: t) else { throw EditError.outsideTimeline }
        let cut = cuts[loc.index]
        guard let clip = clip(cut.clipID) else { throw EditError.cutNotFound }
        var at = snap(clip, loc.sourceTime)
        if let timelapse = cut.timelapse {
            // a timelapse splits between two of its pictures, so the two halves keep every picture the whole had
            let step = timelapse.interval.value
            let offset = CMTimeConvertScale(CMTimeSubtract(at, cut.start.cmTime), timescale: 600, method: .roundHalfAwayFromZero).value
            at = CMTimeAdd(cut.start.cmTime, CMTime(value: ((offset + step / 2) / step) * step, timescale: 600))
        }
        guard CMTimeCompare(at, cut.start.cmTime) > 0, CMTimeCompare(at, cut.end.cmTime) < 0 else { throw EditError.onBoundary }
        var left = cut, right = cut
        left.id = UUID(); right.id = UUID()
        right.gapBefore = nil                           // a gap before the cut stays before its first piece
        left.end = RationalTime(at)
        left.transitionStyle = nil
        left.transitionOut = nil               // the dissolve leaves the cut at its end: the right half keeps it
        left.fadeOut = 0; right.fadeIn = 0     // a fade belongs to the end it was set at
        right.start = RationalTime(at)
        cuts.replaceSubrange(loc.index...loc.index, with: [left, right])
        touch()
        return (left.id, right.id)
    }

    public enum FrameScope: Hashable, Sendable { case cut, source, project }

    public func pictureAdjust(for cut: Cut) -> ClipAdjust? {
        let value = cut.frameAdjust ?? clipAdjusts?[cut.clipID]
        return value?.isIdentity == true ? nil : value
    }

    public func pictureFill(for cut: Cut) -> Bool? { cut.frameFill ?? clipFills?[cut.clipID] }

    public mutating func setFrame(cutID: UUID, adjust: ClipAdjust, fill: Bool? = nil, scope: FrameScope = .cut) {
        guard let index = cuts.firstIndex(where: { $0.id == cutID }) else { return }
        let source = cuts[index].clipID
        var changed = false
        func update(_ i: Int) {
            let clip = cuts[i].clipID
            let value = adjust == (clipAdjusts?[clip] ?? ClipAdjust()) ? nil : adjust
            if cuts[i].frameAdjust != value { cuts[i].frameAdjust = value; changed = true }
            if let fill, cuts[i].frameFill != fill { cuts[i].frameFill = fill; changed = true }
        }
        if scope == .cut { update(index) }
        else {
            for i in cuts.indices where scope == .project || cuts[i].clipID == source { update(i) }
        }
        if changed { touch() }
    }

    /// Sets one clip's turn, mirror and crop (nil or an adjustment that changes nothing = as filmed again).
    public mutating func setClipAdjust(clipID: UUID, adjust: ClipAdjust?) {
        var all = clipAdjusts ?? [:]
        all[clipID] = adjust.flatMap { $0.isIdentity ? nil : $0 }
        clipAdjusts = all.isEmpty ? nil : all
        touch()
    }

    /// Sets how one clip fills a chosen canvas (nil = the output's choice again).
    public mutating func setClipFill(clipID: UUID, fill: Bool?) {
        for i in cuts.indices where cuts[i].clipID == clipID { cuts[i].frameFill = nil }
        var fills = clipFills ?? [:]
        fills[clipID] = fill
        clipFills = fills.isEmpty ? nil : fills
        touch()
    }

    public mutating func setDeleted(_ deleted: Bool, cutID: UUID) throws {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        cuts[i].isDeleted = deleted
        touch()
    }

    /// The index of the cut before the cut boundary nearest to `t`, when that boundary lies within `tolerance` seconds.
    public func boundary(nearTimeline t: CMTime, tolerance: Double) -> Int? {
        guard cuts.count > 1 else { return nil }
        let starts = timelineStarts()
        var best: (index: Int, distance: Double)?
        for k in 0..<(cuts.count - 1) {
            let distance = abs(starts[k + 1].seconds - t.seconds)
            if best == nil || distance < best!.distance { best = (k, distance) }
        }
        guard let best, best.distance <= tolerance else { return nil }
        return best.index
    }

    /// Whether the cut before boundary `index` and the cut after it are pieces of the same file, in one run, with the same look.
    public func canJoin(boundary index: Int) -> Bool {
        guard cuts.indices.contains(index), cuts.indices.contains(index + 1) else { return false }
        let a = cuts[index], b = cuts[index + 1]
        return a.clipID == b.clipID && a.end == b.start && track(of: a) == track(of: b)
            && (b.gapBefore?.cmTime ?? .zero) == .zero && a.hasSameSettings(as: b)
    }

    /// Re-joins a cut with the next one when they are contiguous pieces of the same clip with the same state.
    public mutating func joinWithNext(cutID: UUID) throws {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }), i + 1 < cuts.count else { throw EditError.cutNotFound }
        let a = cuts[i], b = cuts[i + 1]
        guard canJoin(boundary: i) else { throw EditError.onBoundary }
        var joined = a
        joined.end = b.end
        joined.fadeOut = b.fadeOut
        joined.transitionOut = b.transitionOut
        joined.transitionStyle = b.transitionStyle
        cuts.replaceSubrange(i...(i + 1), with: [joined])
        touch()
    }

    // MARK: - Speed, volume, mute

    @discardableResult
    public mutating func setSpeed(_ speed: Double, cutID: UUID) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        let clamped = min(max(speed, Cut.speedRange.lowerBound), Cut.speedRange.upperBound)
        guard cuts[i].speed != clamped else { return false }
        cuts[i].speed = clamped
        touch()
        return true
    }

    @discardableResult
    public mutating func setVolume(_ volume: Double, cutID: UUID) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        let clamped = min(max(volume, Cut.volumeRange.lowerBound), Cut.volumeRange.upperBound)
        guard cuts[i].volume != clamped else { return false }
        cuts[i].volume = clamped
        touch()
        return true
    }

    @discardableResult
    public mutating func setFades(fadeIn: Double, fadeOut: Double, cutID: UUID) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        func clamp(_ x: Double) -> Double { ((min(max(x, Cut.fadeRange.lowerBound), Cut.fadeRange.upperBound)) * 10).rounded() / 10 }
        let (a, b) = (clamp(fadeIn), clamp(fadeOut))
        guard cuts[i].fadeIn != a || cuts[i].fadeOut != b else { return false }
        cuts[i].fadeIn = a
        cuts[i].fadeOut = b
        touch()
        return true
    }

    @discardableResult
    public mutating func setMuted(_ muted: Bool, cutID: UUID) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        guard cuts[i].isMuted != muted else { return false }
        cuts[i].isMuted = muted
        touch()
        return true
    }

    // MARK: - Transitions

    /// The kept cut that follows `cutIndex` (deleted cuts in between are skipped), or nil for the last kept cut.
    public func nextKeptIndex(after cutIndex: Int) -> Int? {
        guard cuts.indices.contains(cutIndex) else { return nil }
        return ((cutIndex + 1)..<cuts.count).first { !cuts[$0].isDeleted }
    }

    /// Whether a dissolve can sit after this cut: it is kept, another kept cut follows, and neither is retimed (a
    /// dissolve is rendered from the plain footage). A boundary inside one continuous piece of footage (a plain split)
    /// counts too: the dissolve overlaps the end of one cut with the start of the next, so it takes `length` seconds out
    /// of the middle and blends over the gap, like a dissolve over a deleted stretch.
    public func canDissolve(afterCutAt index: Int) -> Bool {
        guard cuts.indices.contains(index), !cuts[index].isDeleted, let next = nextKeptIndex(after: index) else { return false }
        // a timelapse is one made clip with no footage around its ends to blend
        guard cuts[index].timelapse == nil, cuts[next].timelapse == nil else { return false }
        // no dissolve across an empty stretch (a retimed cut can dissolve: its window is rendered at its speed)
        return !(cuts[next].gapBefore.map { CMTimeCompare($0.cmTime, .zero) > 0 } ?? false)
    }

    /// Sets (or with nil removes) the dissolve after a cut. The length is clamped to `Cut.transitionRange`.
    @discardableResult
    public mutating func setTransition(_ seconds: Double?, afterCutID id: UUID) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        var value: Double?
        if let seconds {
            guard canDissolve(afterCutAt: i) else { throw EditError.onBoundary }
            let clamped = min(max(seconds, Cut.transitionRange.lowerBound), Cut.transitionRange.upperBound)
            value = (clamped * 10).rounded() / 10                  // tenths of a second
        }
        guard cuts[i].transitionOut != value else { return false }
        cuts[i].transitionOut = value
        touch()
        return true
    }

    /// The look of the transition after the cut (nil: dissolve). Kept even while there is no transition, so turning one
    /// back on brings its look back.
    @discardableResult
    public mutating func setTransitionStyle(_ style: TransitionStyle?, afterCutID id: UUID) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        let value = style == .dissolve ? nil : style
        guard cuts[i].transitionStyle != value else { return false }
        cuts[i].transitionStyle = value
        touch()
        return true
    }

    // MARK: - Trim, reorder, insert

    public enum Edge: String, Codable, Sendable { case start, end }

    /// Where the footage touching a cut on one side lives, as an index — nil when the cut is at that end of its clip.
    /// The neighbour *on the timeline* is not the neighbour *in the footage* once a cut has been moved, so this looks
    /// through the whole list instead of at `i ± 1`. A second of source belongs to one cut, so there is at most one.
    private func neighbourInFootage(of index: Int, edge: Edge) -> Int? {
        let cut = cuts[index]
        return cuts.indices.first { other in
            guard other != index, cuts[other].clipID == cut.clipID else { return false }
            return edge == .end ? cuts[other].start == cut.end : cuts[other].end == cut.start
        }
    }

    /// Moves the start or end of a cut to `sourceTime` (snapped to a frame by `snap`).
    /// Shortening a cut leaves the footage it gave up on the timeline as a deleted piece next to it, dimmed like a deletion,
    /// so the cuts around it do not move or change (owner's call after build 84: "a hatched piece appears", not the
    /// neighbour taking the footage back). Lengthening takes footage from the piece that holds it, wherever it sits in the
    /// timeline: deleted pieces are swallowed first, then the kept cut after them shrinks (it keeps at least one frame), so
    /// the boundary is pushed along. At the outer edge of the clip there is nothing more to take. Returns false when
    /// nothing changed.
    @discardableResult
    public mutating func trim(cutID: UUID, edge: Edge, to sourceTime: CMTime, snap: (ClipRef, CMTime) -> CMTime) throws -> Bool {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }), let clip = clip(cuts[i].clipID) else { throw EditError.cutNotFound }
        let cut = cuts[i]
        let target = snap(clip, sourceTime)
        let current = edge == .end ? cut.end.cmTime : cut.start.cmTime
        if CMTimeCompare(target, current) == 0 { return false }
        // the cut keeps at least one frame of its own
        guard edge == .end ? CMTimeCompare(target, cut.start.cmTime) > 0 : CMTimeCompare(target, cut.end.cmTime) < 0 else { throw EditError.onBoundary }
        let shrinking = edge == .end ? CMTimeCompare(target, current) < 0 : CMTimeCompare(target, current) > 0

        if shrinking {
            if let n = neighbourInFootage(of: i, edge: edge), cuts[n].isDeleted {
                // a deleted piece already holds the footage next to it: it grows
                if edge == .end { cuts[n].start = RationalTime(target) } else { cuts[n].end = RationalTime(target) }
            } else {
                var off = cut; off.id = UUID(); off.isDeleted = true; off.transitionOut = nil; off.fadeIn = 0; off.fadeOut = 0
                if edge == .end {
                    off.start = RationalTime(target); off.gapBefore = nil
                    cuts.insert(off, at: i + 1)
                } else {
                    off.end = RationalTime(target)            // the gap before the cut now sits before the piece
                    cuts[i].gapBefore = nil
                    cuts.insert(off, at: i)
                }
            }
            let at = cuts.firstIndex { $0.id == cutID }!
            if edge == .end { cuts[at].end = RationalTime(target) } else { cuts[at].start = RationalTime(target) }
            touch()
            return true
        }

        // lengthening: walk the footage past the edge, swallowing deleted pieces, until the target is reached
        var edgeAt = current
        var index = i
        var removed: [UUID] = []
        var besideAllTheWay = true                    // every piece walked so far sits right beside the one before it
        var shorten: (UUID, RationalTime)?
        while CMTimeCompare(edgeAt, target) != 0 {
            guard let n = neighbourInFootage(of: index, edge: edge) else {
                // the outer edge of the clip
                let limit = edge == .end ? clip.duration.cmTime : .zero
                guard edge == .end ? CMTimeCompare(target, limit) <= 0 : CMTimeCompare(target, limit) >= 0 else { throw EditError.onBoundary }
                break
            }
            let piece = cuts[n]
            let far = edge == .end ? piece.end.cmTime : piece.start.cmTime
            let beyond = edge == .end ? CMTimeCompare(target, far) : CMTimeCompare(far, target)   // > 0: the target is past this piece
            let beside = abs(n - index) == 1
            if piece.isDeleted && beyond >= 0 {
                removed.append(piece.id); edgeAt = far; index = n; besideAllTheWay = besideAllTheWay && beside
                continue
            }
            // a kept cut keeps at least one frame; a deleted one that is not reached keeps the rest
            guard beyond < 0 else { throw EditError.onBoundary }
            // past a swallowed deleted piece, a kept cut is pushed only when the whole stretch sits together on the timeline;
            // footage of a cut that was moved elsewhere is not eaten into from afar
            if !piece.isDeleted, !removed.isEmpty, !(besideAllTheWay && beside) { throw EditError.onBoundary }
            shorten = (piece.id, RationalTime(target))
            break
        }
        if let (id, to) = shorten, let k = cuts.firstIndex(where: { $0.id == id }) {
            if edge == .end { cuts[k].start = to } else { cuts[k].end = to }
        }
        for id in removed { removeKeepingGap(id) }
        let at = cuts.firstIndex { $0.id == cutID }!
        if edge == .end { cuts[at].end = RationalTime(target) } else { cuts[at].start = RationalTime(target) }
        touch()
        return true
    }

    /// Removes a cut; the gap before it goes with the cut after it so the rest of its track stays where it is.
    private mutating func removeKeepingGap(_ id: UUID) {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { return }
        if index + 1 < cuts.count, let gap = cuts[index].gapBefore, CMTimeCompare(gap.cmTime, .zero) > 0 {
            let next = cuts[index + 1].gapBefore?.cmTime ?? .zero
            cuts[index + 1].gapBefore = RationalTime(CMTimeAdd(next, gap.cmTime))
        }
        cuts.remove(at: index)
    }

    /// Moves a cut so it ends up at `index` in the cut list (the index it has once it is removed from its old place).
    @discardableResult
    public mutating func moveCut(cutID: UUID, toIndex index: Int) throws -> Bool {
        guard let from = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        let destination = max(0, min(index, cuts.count - 1))
        if destination == from { return false }
        let cut = cuts.remove(at: from)
        cuts.insert(cut, at: destination)
        touch()
        return true
    }

    /// Whether `duplicateCut` can copy this cut: a kept cut that is not part of a speed curve and not a timelapse (those
    /// are made of several pieces or of a baked file, and are copied by making them again).
    public func canDuplicate(cutID: UUID) -> Bool {
        guard let cut = cuts.first(where: { $0.id == cutID }) else { return false }
        return !cut.isDeleted && cut.speedGroup == nil && cut.timelapse == nil
    }

    /// Puts a copy of a cut right after it: the same footage, speed, volume, fades, crop and effects, under a new id.
    /// The original's transition moves to the copy (it leads into the same next cut); the two halves meet in a plain cut.
    @discardableResult
    public mutating func duplicateCut(cutID: UUID) throws -> UUID {
        guard let index = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        guard canDuplicate(cutID: cutID) else { throw EditError.cannotDuplicate }
        var copy = cuts[index]
        copy.id = UUID()
        copy.gapBefore = nil
        cuts[index].transitionOut = nil
        cuts[index].transitionStyle = nil
        cuts.insert(copy, at: index + 1)
        touch()
        return copy.id
    }

    /// Puts a whole clip at timeline position `t`: at an existing boundary, or by splitting the cut under `t`.
    /// `snap` snaps the split point to a frame of the clip that is being split.
    @discardableResult
    public mutating func insertClip(_ clip: ClipRef, atTimeline t: CMTime, moveLayers: Bool = true,
                                    snap: (ClipRef, CMTime) -> CMTime) throws -> UUID {
        guard t.isNumeric, clip.duration.cmTime.isNumeric, clip.duration.cmTime > .zero else { throw EditError.onBoundary }
        let oldDuration = timelineDuration
        let inserting = t < oldDuration && !cuts.isEmpty
        let follows = moveLayers && inserting && (overlays != nil || audioClips != nil || subtitles != nil)
        let keepAnchorsFixed = !moveLayers && inserting && subtitleList.contains { $0.anchorClipID != nil }
        let captions = follows || keepAnchorsFixed ? resolvedSubtitles() : []
        var boundary = CMTimeMaximum(.zero, t)
        var inserted = Cut(clipID: clip.id, start: RationalTime(value: 0, timescale: clip.duration.timescale), end: clip.duration)
        var index = cuts.count
        var replacement: [Cut]?
        var replaced: Int?
        if cuts.isEmpty || t >= oldDuration {
            index = cuts.count
        } else if CMTimeCompare(t, .zero) <= 0 {
            index = 0
        } else if let loc = location(atTimeline: t) {
            let cut = cuts[loc.index]
            guard let owner = self.clip(cut.clipID) else { throw EditError.cutNotFound }
            let at = snap(owner, loc.sourceTime)
            boundary = timelineTime(cutIndex: loc.index, sourceTime: min(max(at, cut.start.cmTime), cut.end.cmTime))
            if CMTimeCompare(at, cut.start.cmTime) <= 0 {
                index = loc.index
                inserted.gapBefore = cut.gapBefore
                cuts[index].gapBefore = nil
            }
            else if CMTimeCompare(at, cut.end.cmTime) >= 0 { index = loc.index + 1 }
            else {
                replaced = loc.index
                var left = cut, right = cut
                left.id = UUID(); right.id = UUID()
                right.gapBefore = nil
                left.end = RationalTime(at)
                left.transitionOut = nil
                left.transitionStyle = nil
                left.fadeOut = 0
                right.fadeIn = 0
                right.start = RationalTime(at)
                replacement = [left, inserted, right]
            }
        } else if let gap = gap(atTimeline: t) {
            index = gap.cutIndex
            if t > gap.range.start { inserted.gapBefore = RationalTime(t - gap.range.start) }
            cuts[index].gapBefore = RationalTime(gap.range.end - t)
        } else {
            throw EditError.outsideTimeline
        }
        if !clips.contains(where: { $0.id == clip.id }) { clips.append(clip) }
        if let replaced, let replacement { cuts.replaceSubrange(replaced...replaced, with: replacement) } else { cuts.insert(inserted, at: index) }
        if follows && boundary < oldDuration {
            makeRoomForScene(at: boundary, duration: timelineDuration - oldDuration, captions: captions)
        } else if keepAnchorsFixed {
            keepCaptionTimes(captions)
        }
        touch()
        return inserted.id
    }

    // MARK: - Playback (skip deleted cuts)

    /// A dissolve already played the head of the next kept cut. Deleted cuts between
    /// the two retain their full length, so only that next kept cut consumes the overlap.
    private func playbackLength(_ index: Int, overlap: inout CMTime) -> CMTime {
        let cut = cuts[index]
        guard !cut.isDeleted else { return cut.timelineDuration }
        let length = overlap > .zero ? cut.timelineDuration - overlap : cut.timelineDuration
        overlap = cut.transitionOut == nil ? .zero : dissolveLength(afterCutAt: index)
        return length
    }

    /// The player reports output time on each tick. Preserve per-cut rounding and skip deleted
    /// runs at exact boundaries, including a final deleted run at the end of playback.
    public struct PlaybackIndex: Sendable {
        private struct Span: Sendable {
            let timelineStart: CMTime
            let timelineEnd: CMTime
            let outputStart: CMTime
            let outputEnd: CMTime
        }
        private let spans: [Span]
        private let end: CMTime
        private let deleted: DeletedTimeIndex?
        private let fallback: EditProject?

        public init(_ project: EditProject) {
            var cursor = CMTime.zero, output = CMTime.zero, overlap = CMTime.zero
            var parts = [Span]()
            var needsFallback = false
            deleted = project.hasExplicitPlacement ? DeletedTimeIndex(project, placements: project.placements()) : nil
            if deleted == nil {
                for (i, cut) in project.cuts.enumerated() {
                    let length = project.playbackLength(i, overlap: &overlap)
                    if !length.isNumeric || length < .zero { needsFallback = true; break }
                    let timelineEnd = cursor + length
                    if !cut.isDeleted {
                        let next = output + length
                        parts.append(Span(timelineStart: cursor, timelineEnd: timelineEnd, outputStart: output, outputEnd: next))
                        output = next
                    }
                    cursor = timelineEnd
                }
            }
            spans = parts
            end = cursor
            fallback = needsFallback ? project : nil
        }

        /// Ruler labels and the transport clock use the same boundaries as playback.
        /// Inside a hole, show the output position of the next kept span.
        public func keptTime(forTimeline time: CMTime) -> CMTime {
            if let deleted { return deleted.keptTime(time) }
            if let fallback { return fallback.keptTime(forTimeline: time) }
            var lo = 0, hi = spans.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if time < spans[mid].timelineEnd { hi = mid } else { lo = mid + 1 }
            }
            guard lo < spans.count else { return spans.last?.outputEnd ?? .zero }
            let span = spans[lo]
            return span.outputStart + CMTimeMaximum(time - span.timelineStart, .zero)
        }

        public func timelineTime(forKept time: CMTime) -> CMTime {
            if let deleted { return deleted.timelineTime(time) }
            if let fallback { return fallback.timelineTime(forKept: time) }
            var lo = 0, hi = spans.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if time < spans[mid].outputEnd { hi = mid } else { lo = mid + 1 }
            }
            guard lo < spans.count else { return end }
            let span = spans[lo]
            return span.timelineStart + (time - span.outputStart)
        }
    }

    /// Timeline ranges that are played, in order, with touching neighbours merged.
    public func keptTimelineRanges() -> [CMTimeRange] {
        if hasExplicitPlacement { return genericKeptTimelineRanges() }
        var result: [CMTimeRange] = []
        var cursor = CMTime.zero
        var overlap = CMTime.zero
        for (index, cut) in cuts.enumerated() {
            let range = CMTimeRange(start: cursor, duration: playbackLength(index, overlap: &overlap))
            cursor = range.end
            guard !cut.isDeleted else { continue }
            if let last = result.last, CMTimeCompare(last.end, range.start) == 0 {
                result[result.count - 1] = CMTimeRange(start: last.start, end: range.end)
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// If `t` lies in a deleted cut, the start of the next kept range (nil when nothing kept follows).
    /// Otherwise `t` itself. Drives "skip the deleted part" during playback.
    public func playableTime(from t: CMTime) -> CMTime? {
        for range in keptTimelineRanges() {
            if CMTimeCompare(t, range.end) < 0 { return CMTimeCompare(t, range.start) >= 0 ? t : range.start }
        }
        return nil
    }

    /// Position on the "kept only" timeline (deleted cuts removed) for a full-timeline position.
    /// Inside a deleted cut this is the start of what follows.
    public func keptTime(forTimeline t: CMTime) -> CMTime {
        if hasExplicitPlacement { return genericKeptTime(forTimeline: t) }
        var cursor = CMTime.zero, kept = CMTime.zero
        var overlap = CMTime.zero
        for (index, cut) in cuts.enumerated() {
            let length = playbackLength(index, overlap: &overlap)
            let end = CMTimeAdd(cursor, length)
            if CMTimeCompare(t, end) < 0 {
                return cut.isDeleted ? kept : CMTimeAdd(kept, CMTimeMaximum(CMTimeSubtract(t, cursor), .zero))
            }
            if !cut.isDeleted { kept = CMTimeAdd(kept, length) }
            cursor = end
        }
        return kept
    }

    /// A stretch of the full timeline cut into the parts that survive the deleted cuts: each part with where it starts in the
    /// output. A sound or overlay laid over deleted footage is exported (and previewed) in these parts, so the removed
    /// footage takes its slice of the layer with it and the remaining parts join up.
    public func keptPieces(ofTimeline range: CMTimeRange) -> [(timeline: CMTimeRange, outputStart: CMTime)] {
        var pieces: [(timeline: CMTimeRange, outputStart: CMTime)] = []
        let places = hasExplicitPlacement ? placements() : nil
        let deleted = places.map { DeletedTimeIndex(self, placements: $0) }
        let ranges: [CMTimeRange]
        if let deleted, let places {
            ranges = deleted.keptRanges(places.filter { !cuts[$0.cutIndex].isDeleted }.sorted { $0.start < $1.start })
        } else {
            ranges = keptTimelineRanges()
        }
        var output = CMTime.zero
        for kept in ranges {
            if kept.start >= range.end { break }
            let part = range.intersection(kept)
            if !part.isEmpty, part.duration.seconds > 0.0005 {
                let start = deleted?.keptTime(part.start) ?? (output + (part.start - kept.start))
                pieces.append((part, start))
            }
            output = output + kept.duration
        }
        // past the end of the picture (an overlay or sound that runs on): the stretch after the full timeline runs on with
        // the last piece when it touches it (the layer simply continues past the end), otherwise it is a piece of its own
        // A deleted final shot still occupies timeline time. Its audio must never become a tail.
        let keptEnd = deleted?.duration ?? timelineDuration
        if CMTimeCompare(range.end, keptEnd) > 0 {
            let tail = CMTimeRange(start: CMTimeMaximum(range.start, keptEnd), end: range.end)
            if tail.duration.seconds > 0.0005 {
                if let last = pieces.last, CMTimeCompare(last.timeline.end, tail.start) == 0 {
                    pieces[pieces.count - 1] = (CMTimeRange(start: last.timeline.start, end: tail.end), last.outputStart)
                } else {
                    pieces.append((tail, (deleted?.keptTime(keptEnd) ?? keptDuration) + (tail.start - keptEnd)))
                }
            }
        }
        return pieces
    }

    /// Full-timeline position for a position on the kept-only timeline (inverse of `keptTime`).
    public func timelineTime(forKept k: CMTime) -> CMTime {
        if hasExplicitPlacement { return genericTimelineTime(forKept: k) }
        var cursor = CMTime.zero, kept = CMTime.zero
        var overlap = CMTime.zero
        for (index, cut) in cuts.enumerated() {
            let length = playbackLength(index, overlap: &overlap)
            if !cut.isDeleted {
                let keptEnd = CMTimeAdd(kept, length)
                if CMTimeCompare(k, keptEnd) < 0 { return CMTimeAdd(cursor, CMTimeSubtract(k, kept)) }
                kept = keptEnd
            }
            cursor = CMTimeAdd(cursor, length)
        }
        return cursor
    }

    // MARK: - Export

    /// The kept cuts as an `EditPlan`; contiguous cuts of the same clip are merged so an unedited split
    /// exports exactly like the original (one segment, no extra edit-list entries).
    public func editPlan(source: (ClipRef) -> SourceRef, joinFade: Double = 0, audioFile: (AudioClip) -> SourceRef? = { _ in nil }) throws -> EditPlan {
        try editPlanWithMap(source: source, joinFade: joinFade, audioFile: audioFile).plan
    }

    /// The plan, and for every cut the index of the plan segment it went into (nil for deleted cuts). Cuts that merge
    /// into one segment share its index.
    public func editPlanWithMap(source: (ClipRef) -> SourceRef, joinFade: Double = 0, audioFile: (AudioClip) -> SourceRef? = { _ in nil }) throws -> (plan: EditPlan, segmentOfCut: [Int?]) {
        var segments: [CutSegment] = []
        var segmentOfCut = [Int?](repeating: nil, count: cuts.count)
        // With explicit placement the kept cuts go in timeline order and an empty stretch before a cut becomes a gap segment
        // (black and silent). Without it this is exactly the sequential loop it always was.
        let explicit = hasExplicitPlacement
        let places = explicit ? placements() : []
        let removed = explicit ? DeletedTimeIndex(self, placements: places) : nil
        let order: [Int] = explicit
            ? cuts.indices.filter { !cuts[$0].isDeleted }.sorted { (CMTimeCompare(places[$0].start, places[$1].start), $0) < (0, $1) }
            : cuts.indices.filter { !cuts[$0].isDeleted }
        var previousOutputEnd = CMTime.zero
        for index in order {
            let cut = cuts[index]
            guard let clip = clip(cut.clipID) else { throw EditError.cutNotFound }
            if let removed {
                let outputStart = removed.keptTime(places[index].start)
                let gap = CMTimeSubtract(outputStart, previousOutputEnd)
                if gap.seconds > 0.0005 {
                    if !segments.isEmpty { segments[segments.count - 1].transitionOut = nil }     // nothing to dissolve into
                    segments.append(.gap(seconds: gap))
                }
                previousOutputEnd = CMTimeAdd(outputStart, cut.timelineDuration)
            }
            var ref = source(clip)
            ref.fill = pictureFill(for: cut)
            ref.adjust = pictureAdjust(for: cut)
            // a dissolve that no longer makes sense (the cuts became one piece, or one was retimed) is simply not exported
            let dissolve = canDissolve(afterCutAt: index) ? cut.transitionOut : nil
            var candidate = CutSegment(source: ref, start: cut.start, end: cut.end, speed: cut.speed, volume: cut.effectiveVolume,
                                       transitionOut: dissolve, fadeIn: cut.fadeIn, fadeOut: cut.fadeOut)
            candidate.transitionStyle = dissolve == nil ? nil : cut.transitionStyle
            candidate.timelapse = cut.timelapse
            candidate.look = cut.look
            if cut.timelapse != nil { candidate.fadeIn = 0; candidate.fadeOut = 0 }
            // pieces merge back into one segment only when nothing dissolves between them and no fade sits at the join
            if let last = segments.last, last.transitionOut == nil, last.timelapse == nil, candidate.timelapse == nil, last.look == candidate.look, last.source == ref, last.end == cut.start, last.speed == candidate.speed, last.volume == candidate.volume,
               last.fadeOut == 0, candidate.fadeIn == 0 {
                segments[segments.count - 1].end = cut.end
                segments[segments.count - 1].transitionOut = dissolve               // a merged run dissolves out of its last cut
                segments[segments.count - 1].transitionStyle = candidate.transitionStyle
                segments[segments.count - 1].fadeOut = candidate.fadeOut
            } else {
                segments.append(candidate)
            }
            segmentOfCut[index] = segments.count - 1
        }
        guard !segments.isEmpty else { throw EditError.noKeptCuts }
        segments[segments.count - 1].transitionOut = nil           // a dissolve that leaves the last segment goes nowhere
        // a cut that jumps (not the continuation of the previous one) gets a short fade on both sides of the join: no click
        if joinFade > 0 {
            for i in segments.indices.dropLast() {
                let a = segments[i], b = segments[i + 1]
                guard !b.prerendered, !a.prerendered, !a.filler, !b.filler, a.source != b.source || a.end != b.start else { continue }
                segments[i].fadeOut = max(segments[i].fadeOut, joinFade)
                segments[i + 1].fadeIn = max(segments[i + 1].fadeIn, joinFade)
            }
        }
        // overlays: where they show in the output, and black base under any part that runs past the end of the base
        var overlaySegments: [OverlaySegment] = []
        for overlay in overlayList {
            guard let clip = clip(overlay.clipID), CMTimeCompare(overlay.duration, .zero) > 0 else { continue }
            // in parts around deleted footage: the overlay's own source advances with the timeline, so the parts join up
            for piece in keptPieces(ofTimeline: CMTimeRange(start: overlay.timelineStart.cmTime, end: overlay.timelineEnd)) {
                let offset = CMTimeSubtract(piece.timeline.start, overlay.timelineStart.cmTime)
                let start = CMTimeAdd(overlay.start.cmTime, offset), end = CMTimeAdd(start, piece.timeline.duration)
                overlaySegments.append(OverlaySegment(source: source(clip), start: RationalTime(start), end: RationalTime(end), outputStart: RationalTime(piece.outputStart),
                                                      style: overlay.style, volume: overlay.effectiveVolume, lane: overlay.lane))
            }
        }
        overlaySegments.sort { ($0.lane, $0.outputStart.seconds) < ($1.lane, $1.outputStart.seconds) }
        let baseEnd = segments.reduce(CMTime.zero) { CMTimeAdd($0, $1.duration) }
        if let last = overlaySegments.map(\.outputEnd).max(by: { CMTimeCompare($0, $1) < 0 }), CMTimeCompare(last, baseEnd) > 0 {
            segments[segments.count - 1].transitionOut = nil
            segments.append(.gap(seconds: CMTimeSubtract(last, baseEnd)))
        }
        // sound layers (music, a video's sound), at their output times; one that lies past the end of the picture is cut at the end
        var audioSegments: [AudioSegment] = []
        for clip in audioList where CMTimeCompare(clip.duration, .zero) > 0 {
            let reference: SourceRef?
            if let id = clip.clipID, let video = self.clip(id) { reference = source(video) } else { reference = audioFile(clip) }
            guard let reference else { continue }
            // in parts around deleted footage; the fades stay on the first part's start and the last part's end
            let pieces = keptPieces(ofTimeline: CMTimeRange(start: clip.timelineStart.cmTime, end: clip.timelineEnd))
            for (k, piece) in pieces.enumerated() {
                let offset = CMTimeSubtract(piece.timeline.start, clip.timelineStart.cmTime)
                let start = CMTimeAdd(clip.start.cmTime, offset), end = CMTimeAdd(start, piece.timeline.duration)
                audioSegments.append(AudioSegment(source: reference, start: RationalTime(start), end: RationalTime(end), outputStart: RationalTime(piece.outputStart),
                                                  volume: clip.volume, fadeIn: k == 0 ? clip.fadeIn : 0, fadeOut: k == pieces.count - 1 ? clip.fadeOut : 0))
                audioSegments[audioSegments.count - 1].speechEnvelope = dialogueGain(for: clip, timeline: piece.timeline,
                    fadeIn: k == 0 ? clip.fadeIn : 0, fadeOut: k == pieces.count - 1 ? clip.fadeOut : 0)
            }
        }
        audioSegments.sort { CMTimeCompare($0.outputStart.cmTime, $1.outputStart.cmTime) < 0 }
        return (EditPlan(segments: segments, overlays: overlaySegments, audio: audioSegments, subtitles: keptSubtitleCues, subtitleStyle: effectiveSubtitleStyle), segmentOfCut)
    }

    /// The exact cues that would be drawn on the exported picture, after cutting out deleted time.
    public var keptSubtitleCues: [SubtitleCue] {
        guard let subtitles, !subtitles.isEmpty else { return [] }
        let deleted = hasExplicitPlacement ? DeletedTimeIndex(self, placements: placements()) : nil
        return resolvedSubtitles().filter { !$0.segment.isGap }.compactMap { item -> SubtitleCue? in
            let start = deleted?.keptTime(item.start) ?? keptTime(forTimeline: item.start)
            let end = deleted?.keptTime(item.end) ?? keptTime(forTimeline: item.end)
            return CMTimeCompare(end, start) > 0 ? SubtitleCue(start: RationalTime(start), end: RationalTime(end), text: item.segment.text, style: subtitleStyle(for: item.segment)) : nil
        }
    }

    /// Convenience for plain local files.
    public func editPlan(sourceURL: (ClipRef) -> URL) throws -> EditPlan {
        try editPlan(source: { SourceRef(id: $0.assetIdentifier, url: sourceURL($0)) })
    }

    private mutating func touch(_ now: Date = Date()) { modifiedAt = now.millisecondRounded }
    mutating func touchModified() { touch() }
    /// Marks the project as changed now (a copy made in the projects list sorts to the top).
    public mutating func touchNow() { touch() }
}
