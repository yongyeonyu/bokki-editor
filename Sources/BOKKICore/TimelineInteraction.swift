import CoreMedia
import Foundation

/// Screen <-> time mapping of the editor timeline. The playhead stays in the middle of the viewport and the
/// film moves under it, so every position is a function of (pointsPerSecond, viewportWidth, playhead).
public struct TimelineGeometry: Sendable, Equatable {
    public var pointsPerSecond: Double
    public var viewportWidth: Double
    /// Timeline time (seconds) that sits under the playhead.
    public var playhead: Double

    public init(pointsPerSecond: Double, viewportWidth: Double, playhead: Double) {
        self.pointsPerSecond = pointsPerSecond
        self.viewportWidth = viewportWidth
        self.playhead = playhead
    }

    public func x(forSeconds seconds: Double) -> Double { viewportWidth / 2 + (seconds - playhead) * pointsPerSecond }
    public func seconds(forX x: Double) -> Double { playhead + (x - viewportWidth / 2) / pointsPerSecond }

    /// The zoom at which `duration` seconds exactly fill `width` points (clamped to a usable range).
    public static func fit(width: Double, duration: Double) -> Double { min(max(width / max(duration, 0.1), 8), 900) }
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
        if let selected, let i = cuts.firstIndex(where: { $0.id == selected }) {
            let span = spans[i]
            let radius = min(handleRadius, (span.upperBound - span.lowerBound) / 3)
            let nearStart = abs(x - span.lowerBound) <= radius, nearEnd = abs(x - span.upperBound) <= radius
            if nearStart && nearEnd { return .handle(cutIndex: i, edge: abs(x - span.lowerBound) <= abs(x - span.upperBound) ? .start : .end) }
            if nearStart { return .handle(cutIndex: i, edge: .start) }
            if nearEnd { return .handle(cutIndex: i, edge: .end) }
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

    public mutating func begin(x: Double, geometry: TimelineGeometry, project: EditProject, selected: UUID?) {
        startX = x
        moved = false
        hit = project.hitTest(x: x, geometry: geometry, selected: selected)
        // a handle does not trim at once: until the finger has rested on it, the touch scrubs (a quick touch or a drag)
        pendingTrim = nil
        if case .handle(let i, let edge) = hit {
            let cut = project.cuts[i]
            pendingTrim = PendingTrim(cutIndex: i, edge: edge, origin: (edge == .start ? cut.start : cut.end).seconds)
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

    /// Playhead (timeline seconds) for a scrub at `x`: the film follows the finger.
    public func scrubbedPlayhead(x: Double, pointsPerSecond: Double) -> Double? {
        guard case .scrub(let origin) = mode else { return nil }
        return origin - (x - startX) / pointsPerSecond
    }

    /// Source time (seconds) the dragged edge points at.
    public func trimmedSource(x: Double, pointsPerSecond: Double) -> Double? {
        guard case .trim(_, _, let origin) = mode else { return nil }
        return origin + (x - startX) / pointsPerSecond
    }

    public var isTap: Bool { !moved && mode != .idle && { if case .reorder = mode { return false }; return true }() }

    public mutating func end() { mode = .idle; moved = false; hit = .none }
}
