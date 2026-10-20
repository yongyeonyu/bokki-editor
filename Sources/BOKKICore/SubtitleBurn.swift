import AVFoundation
import CoreGraphics
import CoreText
import Foundation

/// A subtitle for the output: when it shows (output time) and what it says.
public struct SubtitleCue: Codable, Hashable, Sendable {
    public var start: RationalTime
    public var end: RationalTime
    public var text: String
    public init(start: RationalTime, end: RationalTime, text: String) { self.start = start; self.end = end; self.text = text }
    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
}

/// Burning subtitles into the picture: each cue is drawn once as a transparent picture of the whole frame (white text on a dark box where
/// the style puts it) and goes through the overlay path, so only the seconds a subtitle shows are re-encoded.
enum SubtitleBurn {
    /// The frame-sized transparent picture with the subtitle in it, `size` in display pixels.
    static func image(text: String, style: SubtitleStyle, size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 8, height > 8, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let fontSize = max(CGFloat(height) * CGFloat(style.size), 8)
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
        let paragraph = { () -> CTParagraphStyle in
            var alignment = CTTextAlignment.center
            return withUnsafeBytes(of: &alignment) { bytes in
                var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: bytes.baseAddress!)
                return CTParagraphStyleCreate(&setting, 1)
            }
        }()
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        let framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let maxWidth = CGFloat(width) * 0.92 - fontSize
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        let boxWidth = ceil(fit.width + fontSize), boxHeight = ceil(fit.height + fontSize * 0.5)
        let margin = CGFloat(height) * 0.05
        // CoreGraphics y grows upwards: the bottom of the picture is y = 0
        let boxY = style.atTop ? CGFloat(height) - margin - boxHeight : margin
        let box = CGRect(x: (CGFloat(width) - boxWidth) / 2, y: boxY, width: boxWidth, height: boxHeight)
        context.setFillColor(CGColor(gray: 0, alpha: 0.6))
        context.addPath(CGPath(roundedRect: box, cornerWidth: fontSize * 0.25, cornerHeight: fontSize * 0.25, transform: nil))
        context.fillPath()
        let textRect = box.insetBy(dx: fontSize / 2, dy: fontSize * 0.25)
        let path = CGPath(rect: textRect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)
        return context.makeImage()
    }

    /// One overlay per cue (on lane 3, above the user's overlays), with its picture written to a temporary movie.
    static func overlays(for cues: [SubtitleCue], style: SubtitleStyle, canvas: CGSize, files: inout [URL]) async throws -> [OverlaySegment] {
        var result: [OverlaySegment] = []
        for cue in cues where !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && CMTimeCompare(cue.duration, .zero) > 0 {
            guard let picture = image(text: cue.text, style: style, size: canvas) else { continue }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-subtitle-\(UUID().uuidString).mov")
            files.append(url)
            try await StillMovie.write(picture, seconds: Int(cue.duration.seconds.rounded(.up)) + 1, to: url)
            result.append(OverlaySegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(cue.duration), outputStart: cue.start,
                                         style: OverlayStyle(opacity: 1, scale: 1, centerX: 0.5, centerY: 0.5), volume: 0, lane: 3))
        }
        return result
    }
}
