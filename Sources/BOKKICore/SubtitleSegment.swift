import Foundation

/// One subtitle of an edit. It belongs to a piece of FOOTAGE: `anchorClipID` + `anchorSource` (a source time of that video) say where it
/// starts, so it follows its cut when cuts are split, trimmed, reordered or given gaps; if that footage is no longer on the
/// timeline (cut away or deleted) the subtitle is hidden but kept. A subtitle with no anchor (over a gap, past the base) sits at the
/// absolute full-timeline time `start`. `start`/`end` are the full-timeline times it had when it was last placed; `end - start` is its length.
/// There is no automatic captioning; segments are typed or imported (FINALiER).
public struct SubtitleSegment: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: RationalTime
    public var end: RationalTime
    public var text: String
    public var speaker: String?
    /// FINALiER's "gap" marker: a stretch with no subtitle, kept so the structure survives a round trip.
    public var isGap: Bool
    public var anchorClipID: UUID?
    public var anchorSource: RationalTime?

    public init(id: UUID = UUID(), start: RationalTime, end: RationalTime, text: String, speaker: String? = nil, isGap: Bool = false,
                anchorClipID: UUID? = nil, anchorSource: RationalTime? = nil) {
        self.id = id; self.start = start; self.end = end; self.text = text; self.speaker = speaker; self.isGap = isGap
        self.anchorClipID = anchorClipID; self.anchorSource = anchorSource
    }

    public var duration: Double { max(end.seconds - start.seconds, 0) }
}

/// How subtitles are drawn (in the preview and when burned into the video): the letter height as a fraction of the picture's height,
/// and whether they sit at the top or the bottom. White text on a dark box.
public struct SubtitleStyle: Codable, Hashable, Sendable {
    public static let sizeRange = 0.025...0.09
    public static let `default` = SubtitleStyle(size: 0.045, atTop: false)
    public var size: Double
    public var atTop: Bool
    public init(size: Double = 0.045, atTop: Bool = false) {
        self.size = min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
        self.atTop = atTop
    }
}

extension EditProject {
    /// Every subtitle shares one look: the chosen size, always at the bottom.
    public var effectiveSubtitleStyle: SubtitleStyle { SubtitleStyle(size: subtitleStyle?.size ?? SubtitleStyle.default.size, atTop: false) }
}

extension ClipRef {
    /// A picture used as an overlay: the app turns it into a short silent movie of its own and refers to that file.
    public static let imagePrefix = "bokki-image:"
    public var isImage: Bool { assetIdentifier.hasPrefix(Self.imagePrefix) }
    /// The movie's file name inside the app's image folder.
    public var imageFileName: String? { isImage ? String(assetIdentifier.dropFirst(Self.imagePrefix.count)) : nil }
}
