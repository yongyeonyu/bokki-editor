import CoreGraphics
import Foundation

/// How one clip's picture is turned, mirrored and cropped before it is placed in the frame. Everything is said as the
/// picture is seen (after the camera's own rotation): the crop first, then the mirror, then the turn.
/// A clip with an adjustment is re-encoded on export; there is no way to turn or crop compressed pictures as they are.
public struct ClipAdjust: Hashable, Sendable, Codable {
    /// Quarter turns clockwise, 0...3.
    public var quarterTurns: Int
    /// Mirrored left to right.
    public var isFlipped: Bool
    /// The part cut away on each side, as a fraction of the seen picture.
    public var cropLeft: Double
    public var cropRight: Double
    public var cropTop: Double
    public var cropBottom: Double
    /// Free rotation on top of the quarter turns, in degrees clockwise (-180…180), and a zoom (0.1…4) about the picture's
    /// centre, both set with two fingers on the preview. The picture keeps its place and size in the frame; a turned or
    /// zoomed picture is cut off at the frame's edges (zoom in to hide the corners a rotation leaves).
    public var angle: Double
    public var zoom: Double
    /// Translation as fractions of the displayed canvas, positive right and down.
    public var offsetX: Double
    public var offsetY: Double

    /// The most that may be cropped away across one direction: something must stay.
    public static let cropLimit = 0.9

    public init(quarterTurns: Int = 0, isFlipped: Bool = false, cropLeft: Double = 0, cropRight: Double = 0, cropTop: Double = 0, cropBottom: Double = 0,
                angle: Double = 0, zoom: Double = 1, offsetX: Double = 0, offsetY: Double = 0) {
        self.angle = min(max(angle, -180), 180)
        self.zoom = min(max(zoom, 0.1), 4)
        self.offsetX = min(max(offsetX, -1), 1)
        self.offsetY = min(max(offsetY, -1), 1)
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4
        self.isFlipped = isFlipped
        let clamp: (Double) -> Double = { min(max($0, 0), Self.cropLimit) }
        var (l, r, t, b) = (clamp(cropLeft), clamp(cropRight), clamp(cropTop), clamp(cropBottom))
        if l + r > Self.cropLimit { r = Self.cropLimit - l }
        if t + b > Self.cropLimit { b = Self.cropLimit - t }
        (self.cropLeft, self.cropRight, self.cropTop, self.cropBottom) = (l, r, t, b)
    }

    public var isCropped: Bool { cropLeft > 0 || cropRight > 0 || cropTop > 0 || cropBottom > 0 }
    public var isIdentity: Bool { quarterTurns == 0 && !isFlipped && !isCropped && angle == 0 && zoom == 1 && offsetX == 0 && offsetY == 0 }

    private enum CodingKeys: String, CodingKey { case quarterTurns, isFlipped, cropLeft, cropRight, cropTop, cropBottom, angle, zoom, offsetX, offsetY }

    // adjustments saved before free rotation have no angle or zoom
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(quarterTurns: try c.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0,
                  isFlipped: try c.decodeIfPresent(Bool.self, forKey: .isFlipped) ?? false,
                  cropLeft: try c.decodeIfPresent(Double.self, forKey: .cropLeft) ?? 0,
                  cropRight: try c.decodeIfPresent(Double.self, forKey: .cropRight) ?? 0,
                  cropTop: try c.decodeIfPresent(Double.self, forKey: .cropTop) ?? 0,
                  cropBottom: try c.decodeIfPresent(Double.self, forKey: .cropBottom) ?? 0,
                  angle: try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0,
                  zoom: try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1,
                  offsetX: try c.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0,
                  offsetY: try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0)
    }

    public func turned(clockwise: Bool) -> ClipAdjust {
        var copy = self
        copy.quarterTurns = (quarterTurns + (clockwise ? 1 : 3)) % 4
        return copy
    }
}

extension JoinLayout {
    /// The kept part of an adjusted clip as a rectangle in the track's own (stored) pixels, or nil without a crop.
    public static func cropRectangle(naturalSize natural: CGSize, preferredTransform t: CGAffineTransform, adjust: ClipAdjust?) -> CGRect? {
        guard let adjust, adjust.isCropped else { return nil }
        let seen = CGRect(origin: .zero, size: natural).applying(t)
        return keptRect(of: seen, adjust: adjust).applying(t.inverted()).standardized
    }

    static func keptRect(of seen: CGRect, adjust: ClipAdjust) -> CGRect {
        CGRect(x: seen.minX + seen.width * adjust.cropLeft, y: seen.minY + seen.height * adjust.cropTop,
               width: seen.width * (1 - adjust.cropLeft - adjust.cropRight), height: seen.height * (1 - adjust.cropTop - adjust.cropBottom))
    }

    /// The clip's own rotation followed by the adjustment: stored pixels to the adjusted picture, and the rectangle that
    /// picture occupies there. Without an adjustment this is the preferred transform and the seen picture.
    static func adjusted(naturalSize natural: CGSize, preferredTransform t: CGAffineTransform, adjust: ClipAdjust?) -> (transform: CGAffineTransform, rect: CGRect) {
        let seen = CGRect(origin: .zero, size: natural).applying(t)
        guard let adjust, !adjust.isIdentity else { return (t, seen) }
        let kept = keptRect(of: seen, adjust: adjust)
        // about the centre of the kept part: mirror, then turn clockwise (y points down on screen, so a positive angle is clockwise)
        var change = CGAffineTransform(translationX: -kept.midX, y: -kept.midY)
        if adjust.isFlipped { change = change.concatenating(CGAffineTransform(scaleX: -1, y: 1)) }
        change = change.concatenating(CGAffineTransform(rotationAngle: CGFloat(adjust.quarterTurns) * .pi / 2))
        let rect = kept.applying(change)
        // the free rotation and zoom turn the picture inside its place; the place (rect) stays the quarter-turned one
        var fine = CGAffineTransform.identity
        if adjust.zoom != 1 { fine = fine.concatenating(CGAffineTransform(scaleX: adjust.zoom, y: adjust.zoom)) }
        if adjust.angle != 0 { fine = fine.concatenating(CGAffineTransform(rotationAngle: CGFloat(adjust.angle) * .pi / 180)) }
        let whole = t.concatenating(change).concatenating(fine)
        // quarter turns leave whole numbers; the sine and cosine do not, so the sizes are rounded back
        let size = adjust.quarterTurns % 2 == 0 ? kept.size : CGSize(width: kept.height, height: kept.width)
        return (whole, CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
    }
}
