import AVFoundation

/// One point of a segment's sound gain: `time` in output seconds from the segment's start, `gain` a fraction of its volume.
public struct FadePoint: Codable, Hashable, Sendable {
    public var time: Double
    public var gain: Double
    public init(time: Double, gain: Double) { self.time = time; self.gain = gain }
}

/// A cut's sound fades as a piecewise-linear gain over its output length. A cut that a dissolve shortens (or an overlay splits)
/// keeps its fades where the timeline has them: each piece plays its own slice of this envelope, so a fade out that runs into
/// the dissolve continues inside the dissolve instead of finishing early, and a fade in that starts in the dissolve is not
/// started again after it.
public enum FadeEnvelope {
    /// The gain points of a whole segment. Its own `fadeShape` when it has one; else the ramps `Renderer.volumeMix` has always
    /// drawn for `fadeIn` / `fadeOut` (each at most half the segment, so they never overlap).
    static func points(of segment: CutSegment) -> [FadePoint] {
        if let shape = segment.fadeShape, !shape.isEmpty { return shape }
        return points(fadeIn: segment.fadeIn, fadeOut: segment.fadeOut, duration: segment.duration.seconds)
    }

    public static func points(fadeIn: Double, fadeOut: Double, duration: Double) -> [FadePoint] {
        guard duration > 0 else { return [FadePoint(time: 0, gain: 1)] }
        let limit = duration / 2
        let fi = CMTime(seconds: min(max(fadeIn, 0), limit), preferredTimescale: 600).seconds
        let fo = CMTime(seconds: min(max(fadeOut, 0), limit), preferredTimescale: 600).seconds
        var points = [FadePoint(time: 0, gain: fi > 0 ? 0 : 1)]
        if fi > 0 { points.append(FadePoint(time: fi, gain: 1)) }
        if fo > 0 {
            if duration - fo > (points.last?.time ?? 0) { points.append(FadePoint(time: duration - fo, gain: 1)) }
            points.append(FadePoint(time: duration, gain: 0))
        } else {
            points.append(FadePoint(time: duration, gain: 1))
        }
        return points
    }

    /// The gain at `t` (held flat before the first point and after the last).
    public static func gain(_ points: [FadePoint], at t: Double) -> Double {
        guard let first = points.first else { return 1 }
        if t <= first.time { return first.gain }
        guard let last = points.last, t < last.time else { return points.last?.gain ?? 1 }
        var left = 0, right = points.count - 1
        while right - left > 1 {
            let middle = (left + right) / 2
            if points[middle].time < t { left = middle } else { right = middle }
        }
        let p = points[left], q = points[right]
        let span = q.time - p.time
        return span > 0 ? p.gain + (q.gain - p.gain) * (t - p.time) / span : q.gain
    }

    /// The slice [from, to] of `points`, moved to start at zero: its end values and every corner inside it.
    public static func slice(_ points: [FadePoint], from: Double, to: Double) -> [FadePoint] {
        guard to > from else { return [FadePoint(time: 0, gain: gain(points, at: from))] }
        var out = [FadePoint(time: 0, gain: gain(points, at: from))]
        for p in points where p.time > from + 1e-9 && p.time < to - 1e-9 { out.append(FadePoint(time: p.time - from, gain: p.gain)) }
        out.append(FadePoint(time: to - from, gain: gain(points, at: to)))
        return out
    }

    /// True when the gain is 1 everywhere (no fade to apply).
    static func isFlat(_ points: [FadePoint]) -> Bool { points.allSatisfy { abs($0.gain - 1) < 1e-9 } }

    /// `segment` as the piece [from, to] (output seconds) of the cut whose whole envelope is `whole`: it gets that slice of the
    /// fades. `fadeIn` / `fadeOut` keep saying how long the faded parts of the piece are (zero when it has none), so every
    /// "does this segment fade" check still sees it.
    static func piece(_ segment: CutSegment, of whole: [FadePoint], from: Double, to: Double) -> CutSegment {
        var piece = segment
        let shape = slice(whole, from: from, to: to)
        if isFlat(shape) {
            piece.fadeShape = nil; piece.fadeIn = 0; piece.fadeOut = 0
            return piece
        }
        piece.fadeShape = shape
        // the faded parts: up to the first full-gain point, and from the last one (one ramp when it never reaches full gain)
        let length = to - from
        if let firstFull = shape.first(where: { abs($0.gain - 1) < 1e-9 })?.time, let lastFull = shape.last(where: { abs($0.gain - 1) < 1e-9 })?.time {
            piece.fadeIn = firstFull
            piece.fadeOut = length - lastFull
        } else {
            piece.fadeIn = 0
            piece.fadeOut = length
        }
        return piece
    }

    /// How far short of its end the last ramp of a stretch stops (see `apply`).
    static let tail = CMTime(value: 2, timescale: 96_000)

    /// Applies `volume` × `points` (+ `extra(t)`, a factor such as a dissolve's cross-fade) to `parameters`, starting at `offset`
    /// on the mix's clock. A factor that is not linear is followed in steps of at most `step` seconds. The next stretch for
    /// the same `parameters` must start at or after this one's end, computed on the same fine clock (96 000 per second):
    /// a start rounded to a coarser timescale can fall inside the last ramp and AVFoundation then throws.
    public static func apply(_ points: [FadePoint], volume: Float, to parameters: AVMutableAudioMixInputParameters, at offset: CMTime,
                      length: Double, extra: ((Double) -> Double)? = nil, step: Double = 0.02) {
        func value(_ t: Double) -> Float { volume * Float(gain(points, at: t) * (extra?(t) ?? 1)) }
        // the corners of the envelope inside [0, length], and steps between them when another factor bends the line
        var times = [0.0] + points.map(\.time).filter { $0 > 0 && $0 < length } + [length]
        if extra != nil {
            var fine: [Double] = []
            for (a, b) in zip(times, times.dropFirst()) {
                let n = max(Int(((b - a) / step).rounded(.up)), 1)
                for k in 0..<n { fine.append(a + (b - a) * Double(k) / Double(n)) }
            }
            times = fine + [length]
        }
        parameters.setVolume(value(0), at: offset)
        // a fine clock, so the steps meet exactly and never overlap
        func at(_ t: Double) -> CMTime { CMTimeAdd(offset, CMTime(seconds: t, preferredTimescale: 96_000)) }
        for (a, b) in zip(times, times.dropFirst()) where b - a > 1e-6 {
            let from = value(a), to = value(b)
            // the last ramp stops two ticks short of the end: the next stretch (another call, a setVolume) starts at a time
            // computed elsewhere and rounded in another timescale, and AVFoundation throws, ending the app, when a new
            // point falls inside an existing ramp (the preview's cut-plus-dissolve sound did, build 88)
            let isLast = b == times.last
            let range = CMTimeRange(start: at(a), end: isLast ? CMTimeSubtract(at(b), Self.tail) : at(b))
            guard CMTimeCompare(range.duration, .zero) > 0 else { continue }
            // a flat stretch is written as a ramp from the value to itself: AVFoundation's mixers do not hold a plain
            // `setVolume` until the next command, they glide to the next one (see VolumeHoldTests)
            parameters.setVolumeRamp(fromStartVolume: from, toEndVolume: to, timeRange: range)
        }
    }
}
