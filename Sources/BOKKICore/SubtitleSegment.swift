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
    /// This subtitle's own look; nil means the project's default look (what a new subtitle gets).
    public var style: SubtitleStyle?

    public init(id: UUID = UUID(), start: RationalTime, end: RationalTime, text: String, speaker: String? = nil, isGap: Bool = false,
                anchorClipID: UUID? = nil, anchorSource: RationalTime? = nil, style: SubtitleStyle? = nil) {
        self.id = id; self.start = start; self.end = end; self.text = text; self.speaker = speaker; self.isGap = isGap
        self.anchorClipID = anchorClipID; self.anchorSource = anchorSource; self.style = style
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, text, speaker, isGap, anchorClipID, anchorSource, style }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(RationalTime.self, forKey: .start)
        end = try c.decode(RationalTime.self, forKey: .end)
        text = try c.decode(String.self, forKey: .text)
        speaker = try c.decodeIfPresent(String.self, forKey: .speaker)
        isGap = try c.decodeIfPresent(Bool.self, forKey: .isGap) ?? false
        anchorClipID = try c.decodeIfPresent(UUID.self, forKey: .anchorClipID)
        anchorSource = try c.decodeIfPresent(RationalTime.self, forKey: .anchorSource)
        style = try c.decodeIfPresent(SubtitleStyle.self, forKey: .style)
    }

    public var duration: Double { max(end.seconds - start.seconds, 0) }
}

/// How a subtitle is drawn (in the preview and when burned into the video). Sizes are fractions of the picture's height, the
/// position is the centre of the text box as fractions of the picture (0.5, 0.9 = bottom middle). White text; a dark box behind
/// it unless `background` is off; a black outline `outline` letter-heights wide when more than 0; bold; a font of the device.
public struct SubtitleStyle: Codable, Hashable, Sendable {
    public static let sizeRange = 0.025...0.09
    public static let outlineRange = 0.0...0.2
    public static let `default` = SubtitleStyle()
    public var size: Double
    /// Kept for old projects (top or bottom); the position is `centerY` now.
    public var atTop: Bool
    public var centerX: Double
    public var centerY: Double
    public var background: Bool
    public var outline: Double
    public var wordHighlight: Bool? = nil
    public var shadow: Double
    public var bold: Bool
    /// A font family of the device (nil: the system's).
    public var font: String?
    /// Slanted letters (from an SRT file's `<i>`).
    public var italic: Bool
    /// The letters' colour as `#RRGGBB` (nil: white), from an SRT file's `<font color>`.
    public var color: String?

    public init(size: Double = 0.045, atTop: Bool = false, centerX: Double = 0.5, centerY: Double? = nil, background: Bool = true,
                outline: Double = 0, shadow: Double = 0, bold: Bool = false, font: String? = nil, italic: Bool = false, color: String? = nil) {
        self.size = min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
        self.atTop = atTop
        self.centerX = min(max(centerX, 0), 1)
        self.centerY = min(max(centerY ?? (atTop ? 0.1 : 0.9), 0), 1)
        self.background = background
        self.outline = min(max(outline, Self.outlineRange.lowerBound), Self.outlineRange.upperBound)
        self.shadow = shadow.isFinite ? min(1, max(0, shadow)) : 0
        self.bold = bold
        self.font = font
        self.italic = italic
        self.color = color.flatMap(Self.normalizedColor)
    }

    /// `#RRGGBB` for `#RGB`, `#RRGGBB` or `RRGGBB` (any case); nil for anything else.
    public static func normalizedColor(_ text: String) -> String? {
        var hex = text.trimmingCharacters(in: .whitespaces).uppercased()
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + hex
    }

    /// The colour as red, green and blue from 0 to 1 (white without one).
    public var rgb: (red: Double, green: Double, blue: Double) {
        guard let color, let value = UInt32(color.dropFirst(), radix: 16) else { return (1, 1, 1) }
        return (Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    private enum CodingKeys: String, CodingKey { case size, atTop, centerX, centerY, background, outline, shadow, wordHighlight, bold, font, italic, color }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let atTop = try c.decodeIfPresent(Bool.self, forKey: .atTop) ?? false
        self.init(size: try c.decodeIfPresent(Double.self, forKey: .size) ?? 0.045, atTop: atTop,
                  centerX: try c.decodeIfPresent(Double.self, forKey: .centerX) ?? 0.5,
                  centerY: try c.decodeIfPresent(Double.self, forKey: .centerY),
                  background: try c.decodeIfPresent(Bool.self, forKey: .background) ?? true,
                  outline: try c.decodeIfPresent(Double.self, forKey: .outline) ?? 0,
                  shadow: try c.decodeIfPresent(Double.self, forKey: .shadow) ?? 0,
                  bold: try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false,
                  font: try c.decodeIfPresent(String.self, forKey: .font),
                  italic: try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false,
                  color: try c.decodeIfPresent(String.self, forKey: .color))
        wordHighlight = try c.decodeIfPresent(Bool.self, forKey: .wordHighlight)
    }
}

extension EditProject {
    /// The look a new subtitle gets (the project's default, set with "save as default"), and what a subtitle without its own look uses.
    public var effectiveSubtitleStyle: SubtitleStyle { subtitleStyle ?? SubtitleStyle.default }

    /// The look of one subtitle: its own, or the default.
    public func subtitleStyle(for segment: SubtitleSegment) -> SubtitleStyle { segment.style ?? effectiveSubtitleStyle }

    public mutating func setSubtitleStyle(id: UUID, style: SubtitleStyle?) throws {
        guard let i = subtitleList.firstIndex(where: { $0.id == id }) else { throw EditError.cutNotFound }
        subtitles![i].style = style
        touchModified()
    }

    /// Makes `style` the look of every subtitle that has none of its own, and of every subtitle added later.
    public mutating func setDefaultSubtitleStyle(_ style: SubtitleStyle) {
        subtitleStyle = style
        touchModified()
    }
}

extension ClipRef {
    /// A picture used as an overlay: the app turns it into a short silent movie of its own and refers to that file.
    public static let imagePrefix = "bokki-image:"
    public var isImage: Bool { assetIdentifier.hasPrefix(Self.imagePrefix) }
    /// The movie's file name inside the app's image folder.
    public var imageFileName: String? { isImage ? String(assetIdentifier.dropFirst(Self.imagePrefix.count)) : nil }
}

public enum CaptionWords {
    /// Use the same spacing and grapheme boundaries in SwiftUI and Core Text.
    public static func ranges(_ text: String) -> [Range<String.Index>] {
        let parts = text.split(whereSeparator: { $0.isWhitespace })
        guard parts.count > 1 else { return [] }
        let step = max(1, (parts.count + 119) / 120)
        return stride(from: 0, to: parts.count, by: step).map { index in
            parts[index].startIndex..<parts[min(index + step, parts.count) - 1].endIndex
        }
    }
}
