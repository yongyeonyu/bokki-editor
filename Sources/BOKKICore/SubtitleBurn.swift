import AVFoundation
import CoreGraphics
import CoreText
import Foundation

/// A subtitle for the output: when it shows (output time) and what it says.
public struct SubtitleCue: Codable, Hashable, Sendable {
    public var start: RationalTime
    public var end: RationalTime
    public var text: String
    /// This cue's own look (nil: the plan's default style).
    public var style: SubtitleStyle?
    public init(start: RationalTime, end: RationalTime, text: String, style: SubtitleStyle? = nil) { self.start = start; self.end = end; self.text = text; self.style = style }
    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
    private enum CodingKeys: String, CodingKey { case start, end, text, style }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(RationalTime.self, forKey: .start); end = try c.decode(RationalTime.self, forKey: .end)
        text = try c.decode(String.self, forKey: .text); style = try c.decodeIfPresent(SubtitleStyle.self, forKey: .style)
    }
}

/// Burning subtitles into the picture: each cue is drawn once as a transparent picture of the whole frame (white text on a dark box where
/// the style puts it) and goes through the overlay path, so only the seconds a subtitle shows are re-encoded.
enum SubtitleBurn {
    /// The frame-sized transparent picture with the subtitle in it, `size` in display pixels.
    static func image(text: String, style: SubtitleStyle, size: CGSize, emphasis: NSRange? = nil) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 8, height > 8, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let fontSize = max(CGFloat(height) * CGFloat(style.size), 8)
        let font = Self.font(style, size: fontSize)
        let paragraph = { () -> CTParagraphStyle in
            var alignment = CTTextAlignment.center
            return withUnsafeBytes(of: &alignment) { bytes in
                var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: bytes.baseAddress!)
                return CTParagraphStyleCreate(&setting, 1)
            }
        }()
        // Core Text snapshots the attributes when creating the framesetter.
        let rgb = style.rgb
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        let styled = NSMutableAttributedString(string: text, attributes: attributes)
        if let emphasis {
            styled.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                                value: CGColor(red: 1, green: 0.82, blue: 0.2, alpha: 1), range: emphasis)
        }
        let framesetter = CTFramesetterCreateWithAttributedString(styled)
        let maxWidth = CGFloat(width) * 0.92 - fontSize
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        let boxWidth = ceil(fit.width + fontSize), boxHeight = ceil(fit.height + fontSize * 0.5)
        // the box is centred where the style puts it, kept inside the picture (CoreGraphics y grows upwards)
        let cx = CGFloat(width) * CGFloat(style.centerX), cy = CGFloat(height) * CGFloat(1 - style.centerY)
        // kept inside the picture, and at the left or bottom edge when the box is larger than the picture
        let box = CGRect(x: max(min(cx - boxWidth / 2, CGFloat(width) - boxWidth), 0), y: max(min(cy - boxHeight / 2, CGFloat(height) - boxHeight), 0), width: boxWidth, height: boxHeight)
        if style.background {
            context.setFillColor(CGColor(gray: 0, alpha: 0.6))
            context.addPath(CGPath(roundedRect: box, cornerWidth: fontSize * 0.25, cornerHeight: fontSize * 0.25, transform: nil))
            context.fillPath()
        }
        let textRect = box.insetBy(dx: fontSize / 2, dy: fontSize * 0.25)
        let path = CGPath(rect: textRect, transform: nil)
        if style.shadow > 0 {
            context.setShadow(offset: CGSize(width: 0, height: -fontSize * 0.08), blur: fontSize * 0.12,
                              color: CGColor(gray: 0, alpha: style.shadow))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if style.outline > 0 {
            // Draw the outline first, then the styled letters.
            var stroked = attributes
            stroked[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = CGColor(gray: 0, alpha: 1)
            stroked[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = CGFloat(style.outline) * 100 * 2   // percent of the font size, both sides
            let outline = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: stroked))
            CTFrameDraw(CTFramesetterCreateFrame(outline, CFRange(location: 0, length: 0), path, nil), context)
        }
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)
        if style.shadow > 0 { context.endTransparencyLayer() }
        return context.makeImage()
    }

    /// The style's font at `size`: the named family or the system's, bold and slanted when asked.
    static func font(_ style: SubtitleStyle, size: CGFloat) -> CTFont {
        let base: CTFont
        if let name = style.font, !name.isEmpty {
            base = CTFontCreateWithName(name as CFString, size, nil)
            if style.bold, !style.italic, let bold = CTFontCreateCopyWithSymbolicTraits(base, size, nil, .boldTrait, .boldTrait) { return bold }
        } else {
            base = CTFontCreateWithName((style.bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString, size, nil)
        }
        guard style.italic else { return base }
        var traits: CTFontSymbolicTraits = .italicTrait
        if style.bold { traits.insert(.boldTrait) }
        if let slanted = CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) { return slanted }
        // a family without an italic face: slant the upright letters
        var skew = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return CTFontCreateWithFontDescriptor(CTFontCopyFontDescriptor(base), size, &skew)
    }

    /// One overlay per cue (on lane 3, above the user's overlays), with its picture written to a temporary movie.
    static func overlays(for cues: [SubtitleCue], style: SubtitleStyle, canvas: CGSize, files: inout [URL]) async throws -> [OverlaySegment] {
        var result: [OverlaySegment] = []
        for cue in cues where !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && CMTimeCompare(cue.duration, .zero) > 0 {
            let resolved = cue.style ?? style
            let words = resolved.wordHighlight == true ? CaptionWords.ranges(cue.text) : []
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-subtitle-\(UUID().uuidString).mov")
            files.append(url)
            if words.isEmpty {
                guard let picture = image(text: cue.text, style: resolved, size: canvas) else { throw CoreError("Subtitle image") }
                try await StillMovie.write(picture, seconds: Int(cue.duration.seconds.rounded(.up)) + 1, to: url)
            } else {
                let times = words.indices.map { CMTime(seconds: cue.duration.seconds * Double($0) / Double(words.count), preferredTimescale: 600000) }
                try await StillMovie.sequence(times: times, duration: cue.duration, alpha: true, to: url) { i in
                    guard let frame = image(text: cue.text, style: resolved, size: canvas, emphasis: NSRange(words[i], in: cue.text))
                    else { throw CoreError("Subtitle image") }
                    return frame
                }
            }
            result.append(OverlaySegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(cue.duration), outputStart: cue.start,
                                         style: OverlayStyle(opacity: 1, scale: 1, centerX: 0.5, centerY: 0.5), volume: 0, lane: 3))
        }
        return result
    }
}
