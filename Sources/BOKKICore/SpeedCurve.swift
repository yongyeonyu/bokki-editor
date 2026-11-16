import CoreMedia
import Foundation

/// One point of a speed curve: where it sits in the piece (0 = start, 1 = end) and the speed there.
public struct SpeedPoint: Codable, Hashable, Sendable {
    public var position: Double
    public var speed: Double
    public init(_ position: Double, _ speed: Double) {
        self.position = position
        self.speed = speed
    }
}

/// Ready-made curves, like the editors' speed curve presets. A beginner picks one and then drags its points.
public enum SpeedCurvePreset: String, CaseIterable, Sendable {
    case montage, hero, bullet, flashIn, flashOut, speedUp, slowDown

    public var title: String {
        switch self {
        case .montage: tr("Montage", "몽타주")
        case .hero: tr("Hero", "히어로")
        case .bullet: tr("Bullet", "불릿")
        case .flashIn: tr("Flash in", "플래시 인")
        case .flashOut: tr("Flash out", "플래시 아웃")
        case .speedUp: tr("Speed up", "점점 빠르게")
        case .slowDown: tr("Slow down", "점점 느리게")
        }
    }

    public var points: [SpeedPoint] {
        switch self {
        case .montage: [SpeedPoint(0, 2), SpeedPoint(0.3, 0.5), SpeedPoint(0.5, 0.5), SpeedPoint(0.7, 0.5), SpeedPoint(1, 2)]
        case .hero: [SpeedPoint(0, 2), SpeedPoint(0.35, 2), SpeedPoint(0.5, 0.3), SpeedPoint(0.65, 2), SpeedPoint(1, 2)]
        case .bullet: [SpeedPoint(0, 3), SpeedPoint(0.3, 0.4), SpeedPoint(0.7, 0.4), SpeedPoint(1, 3)]
        case .flashIn: [SpeedPoint(0, 6), SpeedPoint(0.4, 1), SpeedPoint(1, 1)]
        case .flashOut: [SpeedPoint(0, 1), SpeedPoint(0.6, 1), SpeedPoint(1, 6)]
        case .speedUp: [SpeedPoint(0, 0.5), SpeedPoint(1, 4)]
        case .slowDown: [SpeedPoint(0, 4), SpeedPoint(1, 0.5)]
        }
    }
}

public enum SpeedCurve {
    /// Speeds a curve point can take (the same range as a constant speed).
    public static let range = Cut.speedRange

    /// The speed at `position` (0…1): straight lines between the points on a log scale, so 0.5x → 2x passes 1x halfway,
    /// eased so the pieces change speed smoothly near each point.
    public static func value(_ points: [SpeedPoint], at position: Double) -> Double {
        let sorted = points.sorted { $0.position < $1.position }
        guard let first = sorted.first, let last = sorted.last else { return 1 }
        if position <= first.position { return clamp(first.speed) }
        if position >= last.position { return clamp(last.speed) }
        for (a, b) in zip(sorted, sorted.dropFirst()) where position <= b.position {
            let span = b.position - a.position
            guard span > 0 else { return clamp(b.speed) }
            let f = (position - a.position) / span
            let eased = f * f * (3 - 2 * f)
            return clamp(exp2(log2(clamp(a.speed)) + (log2(clamp(b.speed)) - log2(clamp(a.speed))) * eased))
        }
        return clamp(last.speed)
    }

    public static func clamp(_ speed: Double) -> Double { min(max(speed, range.lowerBound), range.upperBound) }

    /// How many constant-speed pieces a curve over `seconds` of footage becomes: about one per 0.2 s, 4 to 40.
    static func pieceCount(seconds: Double) -> Int { min(max(Int((seconds / 0.2).rounded()), 4), 40) }
}

extension EditProject {
    /// The cuts of the curve-speed run `cutID` belongs to (just the cut when it has no curve).
    public func speedGroupRange(ofCut cutID: UUID) -> ClosedRange<Int>? {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { return nil }
        guard let group = cuts[i].speedGroup else { return i...i }
        var lo = i, hi = i
        while lo > 0, cuts[lo - 1].speedGroup == group { lo -= 1 }
        while hi + 1 < cuts.count, cuts[hi + 1].speedGroup == group { hi += 1 }
        return lo...hi
    }

    /// The curve of the run `cutID` belongs to, or nil for a constant-speed cut.
    public func speedCurve(ofCut cutID: UUID) -> [SpeedPoint]? {
        guard let range = speedGroupRange(ofCut: cutID) else { return nil }
        return cuts[range.lowerBound].speedCurve
    }

    /// Puts a speed curve on the cut (or the run it belongs to), or takes it off (nil: one cut at `constant` speed).
    /// The run is first joined back into one piece of footage, then cut into short pieces at frame boundaries (`snap`),
    /// each at the curve's speed in its middle. The first piece keeps the cut's id, gap and fade in; the last keeps the
    /// fade out and the dissolve into the next cut. Returns the id of the first piece.
    @discardableResult
    public mutating func setSpeedCurve(_ points: [SpeedPoint]?, constant: Double = 1, cutID: UUID,
                                       snap: (ClipRef, CMTime) -> CMTime = { $1 }) throws -> UUID {
        guard let range = speedGroupRange(ofCut: cutID) else { throw EditError.cutNotFound }
        let first = cuts[range.lowerBound], last = cuts[range.upperBound]
        var whole = first
        whole.end = last.end
        whole.transitionOut = last.transitionOut
        whole.transitionStyle = last.transitionStyle
        whole.fadeOut = last.fadeOut
        whole.speedGroup = nil
        whole.speedCurve = nil
        whole.speed = SpeedCurve.clamp(constant)
        guard let points, points.count >= 2, let clip = clip(first.clipID) else {
            cuts.replaceSubrange(range, with: [whole])
            touchModified()
            return whole.id
        }
        let start = first.start.cmTime, length = CMTimeSubtract(last.end.cmTime, start)
        let count = SpeedCurve.pieceCount(seconds: length.seconds)
        // piece boundaries on frames, strictly increasing, the ends exactly the cut's ends
        var bounds: [CMTime] = [start]
        for k in 1..<count {
            let raw = CMTimeAdd(start, CMTimeMultiplyByRatio(length, multiplier: Int32(k), divisor: Int32(count)))
            let t = snap(clip, raw)
            if t > bounds.last!, t < last.end.cmTime { bounds.append(t) }
        }
        bounds.append(last.end.cmTime)
        let group = first.speedGroup ?? UUID()
        var pieces: [Cut] = []
        for k in 0..<(bounds.count - 1) {
            var piece = whole
            if k > 0 { piece.id = UUID(); piece.gapBefore = nil; piece.fadeIn = 0 }
            if k < bounds.count - 2 { piece.fadeOut = 0; piece.transitionOut = nil }
            piece.start = RationalTime(bounds[k])
            piece.end = RationalTime(bounds[k + 1])
            let middle = (CMTimeSubtract(bounds[k], start).seconds + CMTimeSubtract(bounds[k + 1], start).seconds) / 2
            // speeds in steps of 0.05x so neighbouring pieces at the same speed join up on export
            piece.speed = SpeedCurve.clamp((SpeedCurve.value(points, at: middle / max(length.seconds, 1e-9)) * 20).rounded() / 20)
            piece.speedGroup = group
            piece.speedCurve = points
            pieces.append(piece)
        }
        cuts.replaceSubrange(range, with: pieces)
        touchModified()
        return pieces[0].id
    }
}

extension EditProject {
    /// Everything the clip panel sets, for a cut or a whole curve-speed run: a constant speed or a curve, the volume
    /// and mute on every piece, the fade in on the first piece and the fade out on the last. Returns the id of the
    /// (first) piece, which the editor keeps selected: rebuilding a curve gives the other pieces new ids.
    @discardableResult
    public mutating func setClipSettings(speed: Double, curve: [SpeedPoint]?, volume: Double, muted: Bool, fadeIn: Double, fadeOut: Double,
                                         cutID: UUID, snap: (ClipRef, CMTime) -> CMTime = { $1 }) throws -> UUID {
        guard speedGroupRange(ofCut: cutID) != nil else { throw EditError.cutNotFound }
        var id = cutID
        let had = speedCurve(ofCut: cutID)
        if curve != nil || had != nil {
            if curve != had || curve == nil { id = try setSpeedCurve(curve, constant: speed, cutID: cutID, snap: snap) }
        } else {
            try setSpeed(speed, cutID: cutID)
        }
        guard let run = speedGroupRange(ofCut: id) else { throw EditError.cutNotFound }
        for i in run {
            try setVolume(volume, cutID: cuts[i].id)
            try setMuted(muted, cutID: cuts[i].id)
        }
        if run.count == 1 {
            try setFades(fadeIn: fadeIn, fadeOut: fadeOut, cutID: cuts[run.lowerBound].id)
        } else {
            try setFades(fadeIn: fadeIn, fadeOut: 0, cutID: cuts[run.lowerBound].id)
            try setFades(fadeIn: 0, fadeOut: fadeOut, cutID: cuts[run.upperBound].id)
        }
        return cuts[run.lowerBound].id
    }
}
