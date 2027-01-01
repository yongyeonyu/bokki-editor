import Foundation
import CoreGraphics

/// Group untouched sources. Show separate examples once any cut has its own frame.
/// Percentages describe only the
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

    /// A split source can still have an inherited Fit/Fill even when its
    /// examples are now keyed by cut ID. Reset both levels together.
    public static func resetKeys(for guides: [FrameGuide]) -> Set<UUID> {
        var keys = Set<UUID>()
        for guide in guides {
            keys.insert(guide.id)
            keys.insert(guide.cut.clipID)
        }
        return keys
    }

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
    public var frameOverrides: [UUID: Bool] {
        var result = clipFills ?? [:]
        for cut in cuts where cut.frameFill != nil { result[cut.id] = cut.frameFill }
        return result
    }

    public mutating func applyFrameOverrides(_ values: [UUID: Bool]) {
        let before = frameOverrides
        let changed = Set(values.keys).union(before.keys).filter { values[$0] != before[$0] }
        guard !changed.isEmpty else { return }
        // The draft already contains both levels. setClipFill would erase
        // unchanged cut overrides when the source default changes.
        var fills = clipFills ?? [:]
        for clip in clips where changed.contains(clip.id) { fills[clip.id] = values[clip.id] }
        clipFills = fills.isEmpty ? nil : fills
        for i in cuts.indices where changed.contains(cuts[i].id) {
            cuts[i].frameFill = values[cuts[i].id]
        }
        touchModified()
    }

    public func frameGuides(target: CGSize, fill: Bool, overrides: [UUID: Bool],
                            displaySize: (UUID) -> CGSize?) -> [FrameGuide] {
        guard target.width > 0, target.height > 0 else { return [] }
        let individual = Set(cuts.compactMap { $0.frameAdjust != nil || $0.frameFill != nil ? $0.clipID : nil })
        var seen = Set<UUID>()
        return cuts.compactMap { cut in
            let id = individual.contains(cut.clipID) ? cut.id : cut.clipID
            guard !cut.isDeleted, seen.insert(id).inserted, let size = displaySize(cut.clipID),
                  size.width > 0, size.height > 0 else { return nil }
            let adjust = pictureAdjust(for: cut)
            let rect = JoinLayout.adjusted(naturalSize: size, preferredTransform: .identity, adjust: adjust).rect
            let x = rect.width / target.width, y = rect.height / target.height
            guard x.isFinite, y.isFinite, min(x, y) > 0 else { return nil }
            let lost = 1 - min(x, y) / max(x, y)
            return FrameGuide(id: id, cut: cut, displaySize: size, adjust: adjust, axis: x > y ? .horizontal : .vertical,
                              percent: min(99, Int((lost * 100).rounded())), fill: overrides[id] ?? overrides[cut.clipID] ?? fill)
        }
    }
}
