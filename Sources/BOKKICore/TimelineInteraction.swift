import CoreMedia
import FinalierProjectFormatKit
import Foundation

/// The kit's timeline mapping, under the name this module has always used.
///
/// The implementation moved to `FinalierProjectFormatKit` (`FinalierTimelineMapping`, `FinalierTimelineGeometry`) so
/// that "both apps draw the timeline the same way" is one implementation rather than two that happen to agree — which
/// is what it was: this file held a copy, and a copy is what drifts.
///
/// The aliases stay because `App/` is not a Swift Package target and there is no Xcode project in this repository, so a
/// rename there could not be compile-checked. Delete them once `App/` becomes a target.
public typealias TimelineMapping = FinalierTimelineMapping
public typealias TimelineGeometry = FinalierTimelineGeometry

extension EditProject {
    /// How the timeline is drawn: the whole of it, deleted cuts included (`compressDeleted: false`), or only the
    /// footage that plays, with the deleted stretches closed up.
    public func timelineMapping(compressDeleted: Bool) -> TimelineMapping {
        let total = extendedDuration.seconds
        guard compressDeleted else { return .whole(total) }
        var kept = keptTimelineRanges().compactMap { range -> ClosedRange<Double>? in
            let lo = range.start.seconds, hi = range.end.seconds
            return hi - lo > 0.0005 ? lo...hi : nil
        }
        // nothing plays: showing the footage beats showing an empty film
        guard !kept.isEmpty else { return .whole(total) }
        // what runs past the end of the picture (a sound, an overlay, a subtitle) keeps its room at the end
        let last = kept[kept.count - 1]
        if total > last.upperBound + 0.0005 { kept[kept.count - 1] = last.lowerBound...total }
        let drawn = kept.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
        // nothing was cut away: the plain mapping
        guard abs(drawn - total) > 0.0005 else { return .whole(total) }
        return TimelineMapping(kept: kept, total: total)
    }
}

public enum TimelineHit: Equatable, Sendable {
    case none
    case cut(Int)
    case handle(cutIndex: Int, edge: EditProject.Edge)
}

extension EditProject {
    /// x range of each cut on screen, in cut order.
    public func cutSpans(_ g: TimelineGeometry) -> [ClosedRange<Double>] {
        if hasExplicitPlacement {
            return placements().map { place in
                let lower = g.x(forSeconds: place.start.seconds), upper = g.x(forSeconds: max(place.end.seconds, place.start.seconds))
                return lower <= upper ? lower...upper : 0...0
            }
        }
        // where each cut is drawn: a dissolve pulls the next cut back over the end of this one, so the span starts there
        let starts = timelineStarts()
        return cuts.indices.map { i in
            let start = starts[i].seconds
            // a cut whose length is negative or not a number (a damaged project) counts as empty instead of making the range invalid
            let length = cuts[i].timelineDuration.seconds
            let end = start + (length.isFinite ? max(length, 0) : 0)
            let lower = g.x(forSeconds: start), upper = g.x(forSeconds: end)
            return lower <= upper ? lower...upper : 0...0
        }
    }

    /// What is under a touch at `x`. Only the selected cut has trim handles; a handle wins over the cut body
    /// near an edge. The grab radius shrinks on very short cuts so both handles stay reachable.
    public func hitTest(x: Double, geometry g: TimelineGeometry, selected: UUID?, handleRadius: Double = 18) -> TimelineHit {
        let spans = cutSpans(g)
        // a curve-speed run is one piece on screen: its handles are the run's ends (the first piece's start, the last one's end)
        if let selected, let run = speedGroupRange(ofCut: selected) {
            let span = spans[run.lowerBound].lowerBound...spans[run.upperBound].upperBound
            let radius = min(handleRadius, (span.upperBound - span.lowerBound) / 3)
            let nearStart = abs(x - span.lowerBound) <= radius, nearEnd = abs(x - span.upperBound) <= radius
            if nearStart && nearEnd {
                return abs(x - span.lowerBound) <= abs(x - span.upperBound) ? .handle(cutIndex: run.lowerBound, edge: .start) : .handle(cutIndex: run.upperBound, edge: .end)
            }
            if nearStart { return .handle(cutIndex: run.lowerBound, edge: .start) }
            if nearEnd { return .handle(cutIndex: run.upperBound, edge: .end) }
        }
        for (i, span) in spans.enumerated() where span.contains(x) { return .cut(i) }
        return .none
    }

    /// Where a dragged cut should land: the number of OTHER cuts whose centre is left of the pointer.
    public func reorderDestination(draggingIndex: Int, x: Double, geometry g: TimelineGeometry) -> Int {
        let spans = cutSpans(g)
        var count = 0
        for (i, span) in spans.enumerated() where i != draggingIndex {
            if (span.lowerBound + span.upperBound) / 2 < x { count += 1 }
        }
        return count
    }
}

/// A touch on the timeline: it starts as a scrub, a trim (when it began on a handle) or, after a long press on
/// a cut, a reorder. Pure state so the rules can be tested without a screen.
public struct TimelineInteraction: Sendable, Equatable {
    public enum Mode: Equatable, Sendable {
        case idle
        case scrub(originPlayhead: Double)
        case trim(cutIndex: Int, edge: EditProject.Edge, originSource: Double)
        case reorder(cutIndex: Int)
    }

    /// A handle touched but not yet held: it trims only after the finger has rested on it (see `longPress`).
    public struct PendingTrim: Equatable, Sendable {
        public var cutIndex: Int
        public var edge: EditProject.Edge
        public var origin: Double
    }

    public private(set) var mode: Mode = .idle
    public private(set) var pendingTrim: PendingTrim?
    public private(set) var startX: Double = 0
    public private(set) var hit: TimelineHit = .none
    /// Moved far enough to count as a drag rather than a tap or a long press.
    public private(set) var moved = false

    public static let dragThreshold = 10.0   // same as the system long-press tolerance: a resting finger on a real screen wobbles a few points

    public init() {}

    /// - Parameter armedEdge: the handle of the selected cut that was tapped (selected) before this touch. A touch that
    ///   starts on that handle trims at once; the other handle still waits for a hold.
    public mutating func begin(x: Double, geometry: TimelineGeometry, project: EditProject, selected: UUID?, armedEdge: EditProject.Edge? = nil) {
        startX = x
        moved = false
        hit = project.hitTest(x: x, geometry: geometry, selected: selected)
        // a handle does not trim at once: until the finger has rested on it, the touch scrubs (a quick touch or a drag)
        pendingTrim = nil
        if case .handle(let i, let edge) = hit {
            let cut = project.cuts[i]
            pendingTrim = PendingTrim(cutIndex: i, edge: edge, origin: (edge == .start ? cut.start : cut.end).seconds)
            if edge == armedEdge, let selected, project.speedGroupRange(ofCut: selected)?.contains(i) == true {
                mode = .trim(cutIndex: i, edge: edge, originSource: pendingTrim!.origin)
                pendingTrim = nil
                return
            }
        }
        mode = .scrub(originPlayhead: geometry.playhead)
    }

    /// Updates `moved`; returns true when this movement is what first made it a drag.
    @discardableResult
    public mutating func update(x: Double) -> Bool {
        guard !moved, abs(x - startX) > Self.dragThreshold else { return false }
        moved = true
        return true
    }

    /// A long press without movement on a cut body starts a reorder.
    @discardableResult
    public mutating func longPress() -> Bool {
        guard !moved else { return false }
        if let trim = pendingTrim {
            mode = .trim(cutIndex: trim.cutIndex, edge: trim.edge, originSource: trim.origin)
            return true
        }
        guard case .cut(let i) = hit else { return false }
        mode = .reorder(cutIndex: i)
        return true
    }

    /// Playhead (timeline seconds) for a scrub at `x`: the film follows the finger. With the deleted footage
    /// squeezed out of the drawn timeline the finger moves over the edit, not over the footage, so the jump is
    /// measured on the drawn timeline and turned back into a timeline position.
    public func scrubbedPlayhead(x: Double, pointsPerSecond: Double, mapping: TimelineMapping = TimelineMapping.whole(0)) -> Double? {
        guard case .scrub(let origin) = mode else { return nil }
        let delta = (x - startX) / pointsPerSecond
        guard mapping.isCompressed else { return origin - delta }
        return mapping.timeline(mapping.display(origin) - delta)
    }

    /// Source time (seconds) the dragged edge points at.
    public func trimmedSource(x: Double, pointsPerSecond: Double) -> Double? {
        guard case .trim(_, _, let origin) = mode else { return nil }
        return origin + (x - startX) / pointsPerSecond
    }

    public var isTap: Bool { !moved && mode != .idle && { if case .reorder = mode { return false }; return true }() }

    /// The handle a touch began on, when it was one (a tap on it selects that handle).
    public var touchedHandle: EditProject.Edge? { if case .handle(_, let edge) = hit { return edge }; return nil }

    public mutating func end() { mode = .idle; moved = false; hit = .none }
}
