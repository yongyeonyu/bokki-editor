import AVFoundation

/// A cut played as a timelapse: one picture every `interval` of its footage, shown at `fps` pictures a second. One hour at
/// one picture a second and 30 fps is two minutes. The cut has no sound of its own (the footage's sound sped up that much
/// means nothing). The pictures are made once by `TimelapseBaker` and that file is what the preview and the export play.
public struct Timelapse: Codable, Hashable, Sendable {
    /// Footage time between two pictures, on a 600 tick clock (the movie timescale of iPhone files).
    public var interval: RationalTime
    /// Pictures a second in the result.
    public var fps: Int

    public init(interval: RationalTime, fps: Int) {
        self.interval = RationalTime(CMTimeConvertScale(interval.cmTime, timescale: 600, method: .roundHalfAwayFromZero))
        self.fps = min(max(fps, 1), 240)
        if self.interval.value < 1 { self.interval = RationalTime(value: 1, timescale: 600) }
    }

    public init(seconds: Double, fps: Int) {
        self.init(interval: RationalTime(CMTime(seconds: seconds, preferredTimescale: 600)), fps: fps)
    }

    var hasValidTiming: Bool {
        (1...240).contains(fps) && interval.timescale == 600 &&
            interval.value > 0 && interval.value <= Int64.max / Int64(fps)
    }

    /// The intervals the panel offers, in seconds.
    public static let intervals: [Double] = [0.5, 1, 2, 5, 10, 30, 60]
    /// The frame rates the panel offers.
    public static let rates: [Int] = [24, 30, 60]

    /// The offered frame rate nearest to the footage's own (a result at the footage's rate joins the other cuts as a copy).
    public static func rate(nearest fps: Double) -> Int {
        rates.min { abs(Double($0) - fps) < abs(Double($1) - fps) } ?? 30
    }

    /// How much faster than the footage the result plays (interval × fps).
    public var ratio: Double { interval.seconds * Double(fps) }

    /// Pictures made from `sourceDuration` of footage: one at the start of every whole interval, at least one.
    public func frameCount(sourceDuration: CMTime) -> Int {
        let length = CMTimeConvertScale(sourceDuration, timescale: 600, method: .roundTowardZero).value
        return max(1, Int(length / max(interval.value, 1)))
    }

    /// The result's length: `frameCount` pictures at `fps`, exact.
    public func timelineDuration(sourceDuration: CMTime) -> CMTime {
        CMTime(value: CMTimeValue(frameCount(sourceDuration: sourceDuration)), timescale: CMTimeScale(fps))
    }

    /// Footage offsets of the pictures, from the cut's start.
    public func sampleOffsets(sourceDuration: CMTime) -> [CMTime] {
        (0..<frameCount(sourceDuration: sourceDuration)).map { CMTime(value: CMTimeValue($0) * interval.value, timescale: 600) }
    }

    /// Footage offset shown at `offset` into the result.
    public func sourceOffset(forTimelineOffset offset: CMTime) -> CMTime {
        CMTimeMultiplyByRatio(offset, multiplier: Int32(clamping: interval.value * Int64(fps)), divisor: 600)
    }

    /// Where footage `offset` into the cut lands in the result.
    public func timelineOffset(forSourceOffset offset: CMTime) -> CMTime {
        CMTimeMultiplyByRatio(offset, multiplier: 600, divisor: Int32(clamping: max(interval.value * Int64(fps), 1)))
    }

    /// "1 s · 30 fps"
    public var label: String {
        let s = interval.seconds
        let i = s >= 60 ? String(format: tr("%g min", "%g분"), s / 60) : String(format: tr("%g s", "%g초"), s)
        return "\(i) · \(fps) fps"
    }
}

extension EditProject {
    /// Turns a cut into a timelapse (`nil`: back to its footage at its own speed). The cut's speed and speed curve go back
    /// to plain 1×. Subtitles inside the cut shrink (or grow back) with it, those after it move by the change in length;
    /// overlays keep their length and only their start follows the footage it was on; music stays where it is.
    public mutating func setTimelapse(_ timelapse: Timelapse?, cutID: UUID) throws {
        guard let index = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        let start = timelineStart(ofCutAt: index)
        let before = cuts[index]
        var after = before
        after.timelapse = timelapse
        after.speed = 1
        after.speedGroup = nil
        after.speedCurve = nil
        if timelapse != nil { after.transitionOut = nil }
        guard after != before else { return }
        let oldEnd = CMTimeAdd(start, before.timelineDuration)
        cuts[index] = after
        // a dissolve into this cut makes no sense any more either
        if timelapse != nil, let previous = cuts[..<index].lastIndex(where: { !$0.isDeleted }) { cuts[previous].transitionOut = nil }
        let newEnd = CMTimeAdd(start, after.timelineDuration)

        // a timeline time of the old layout in the new one: inside the cut through the footage it shows, after it shifted
        func moved(_ t: CMTime) -> CMTime {
            if CMTimeCompare(t, start) <= 0 { return t }
            if CMTimeCompare(t, oldEnd) >= 0 { return CMTimeAdd(newEnd, CMTimeSubtract(t, oldEnd)) }
            let footage = before.sourceOffset(forTimelineOffset: CMTimeSubtract(t, start))
            // into a timelapse: footage (whole 1/600 s) over interval × fps, exactly, in that unit; the shared mapping
            // rounds to 1/600 s of the result, which is many 1/600 s of footage
            if let lapse = after.timelapse {
                let k = max(lapse.interval.value * Int64(lapse.fps), 1)
                let v = CMTimeConvertScale(footage, timescale: 600, method: .roundHalfAwayFromZero).value
                return CMTimeMinimum(CMTimeAdd(start, CMTime(value: v, timescale: CMTimeScale(clamping: k))), newEnd)
            }
            return CMTimeMinimum(CMTimeAdd(start, after.timelineOffset(forSourceOffset: footage)), newEnd)
        }
        let frame = DissolveFrame.duration
        // Snapped to a frame of the timeline, except a time that lands inside the timelapse: one frame there is
        // interval × fps / fps seconds of footage, and rounding it would lose them for good ("Remove timelapse" put a
        // subtitle back 0.3 s late, 2026-11-28). Unsnapped, removing maps it back exactly.
        func snapped(_ t: CMTime) -> RationalTime {
            if timelapse != nil, CMTimeCompare(t, start) > 0, CMTimeCompare(t, newEnd) < 0 { return RationalTime(t) }
            let frames = (t.seconds / frame.seconds).rounded()
            return RationalTime(CMTimeMultiply(frame, multiplier: Int32(clamping: Int(frames))))
        }
        if var list = subtitles {
            for i in list.indices {
                let a = snapped(moved(list[i].start.cmTime)), b = snapped(moved(list[i].end.cmTime))
                list[i].start = a
                // the time written here is where it shows; an old footage anchor would move it again
                list[i].anchorClipID = nil; list[i].anchorSource = nil
                // a subtitle squeezed below one frame keeps one frame
                list[i].end = b > a ? b : RationalTime(CMTimeAdd(a.cmTime, frame))
            }
            subtitles = list
        }
        if var list = overlays {
            for i in list.indices { list[i].timelineStart = snapped(moved(list[i].timelineStart.cmTime)) }
            overlays = list
        }
        touchModified()
    }
}
