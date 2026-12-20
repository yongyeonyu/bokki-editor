import Foundation
import CoreGraphics

/// One example per source on the main timeline. A framing choice affects all
/// its cuts, including those restored later. Percentages describe only the
/// extra crop caused by Fill, after any crop and quarter turns by the user.
public struct FrameGuide: Identifiable, Sendable {
    public enum Axis: Sendable { case horizontal, vertical }
    public let id: UUID
    public let cut: Cut
    public let displaySize: CGSize
    public let adjust: ClipAdjust?
    public let axis: Axis
    public let percent: Int
    public let fill: Bool

    public var crops: Bool { fill && percent > 0 }

    /// Thumbnails already have the camera rotation baked in.
    public func placement(in size: CGSize) -> CGAffineTransform {
        JoinLayout.transform(naturalSize: displaySize, preferredTransform: .identity,
                             targetNaturalSize: size, targetTransform: .identity, fill: fill, adjust: adjust)
    }

    public var sourceRect: CGRect {
        JoinLayout.cropRectangle(naturalSize: displaySize, preferredTransform: .identity, adjust: adjust)
            ?? CGRect(origin: .zero, size: displaySize)
    }
}

extension EditProject {
    public func frameGuides(target: CGSize, fill: Bool, overrides: [UUID: Bool],
                            displaySize: (UUID) -> CGSize?) -> [FrameGuide] {
        guard target.width > 0, target.height > 0 else { return [] }
        var seen = Set<UUID>()
        return cuts.compactMap { cut in
            let id = cut.clipID
            guard !cut.isDeleted, seen.insert(id).inserted, let size = displaySize(id),
                  size.width > 0, size.height > 0 else { return nil }
            let adjust = clipAdjusts?[id]
            let rect = JoinLayout.adjusted(naturalSize: size, preferredTransform: .identity, adjust: adjust).rect
            let x = rect.width / target.width, y = rect.height / target.height
            guard x.isFinite, y.isFinite, min(x, y) > 0 else { return nil }
            let lost = 1 - min(x, y) / max(x, y)
            return FrameGuide(id: id, cut: cut, displaySize: size, adjust: adjust, axis: x > y ? .horizontal : .vertical,
                              percent: min(99, Int((lost * 100).rounded())), fill: overrides[id] ?? fill)
        }
    }
}
