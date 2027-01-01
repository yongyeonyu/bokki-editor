import CoreMedia
import Foundation

/// How an overlay is drawn over the base picture: opacity, size (fraction of the frame's width) and where its centre sits
/// (fractions of the frame, 0 = left / top, 1 = right / bottom).
public struct OverlayStyle: Codable, Hashable, Sendable {
    public static let scaleRange = 0.1...1.0
    public static let stretchRange = 0.2...5.0
    public static let `default` = OverlayStyle(opacity: 1, scale: 0.4, centerX: 0.75, centerY: 0.75)

    public struct Keyframe: Hashable, Codable, Sendable {
        public let time: Double
        let x, y, scale, opacity: Double
        public init(time: Double, style: OverlayStyle) {
            self.time = time
            x = style.centerX
            y = style.centerY
            scale = style.scale
            opacity = style.opacity
        }
    }

    // Times are measured in the overlay source, so cutting out a section never restarts a move.
    public private(set) var keyframes: [Keyframe]?
    public mutating func setMotion(_ frames: [Keyframe]) {
        let sorted = frames.filter {
            $0.time.isFinite && $0.time >= 0 && (0...1).contains($0.x) && (0...1).contains($0.y) &&
            Self.scaleRange.contains($0.scale) && (0...1).contains($0.opacity)
        }.sorted { $0.time < $1.time }
        var unique = [Keyframe]()
        for frame in sorted where unique.last?.time != frame.time { unique.append(frame) }
        keyframes = unique.count >= 2 ? unique : nil
    }

    public func evaluated(at seconds: Double) -> Self {
        guard let frames = keyframes, let first = frames.first, let last = frames.last, seconds.isFinite else { return self }
        var low = 0, high = frames.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if frames[mid].time <= seconds { low = mid } else { high = mid }
        }
        let a = frames[low], b = frames[high]
        let t = seconds <= first.time ? 0 : seconds >= last.time ? 1 : (seconds - a.time) / (b.time - a.time)
        var copy = self
        copy.centerX = a.x + (b.x - a.x) * t
        copy.centerY = a.y + (b.y - a.y) * t
        copy.scale = a.scale + (b.scale - a.scale) * t
        copy.opacity = a.opacity + (b.opacity - a.opacity) * t
        return copy
    }

    public var opacity: Double
    public var scale: Double
    public var centerX: Double
    public var centerY: Double
    /// Extra width / height factors on top of `scale`: dragging a side handle stretches the picture one way; 1 keeps its shape.
    public var stretchX: Double
    public var stretchY: Double
    /// Crop: the fraction of the picture cut away from each side (as the picture is seen). The rest stays where it was.
    public var cropLeft: Double, cropRight: Double, cropTop: Double, cropBottom: Double
    public static let maxCrop = 0.9
    public var isCropped: Bool { cropLeft > 0 || cropRight > 0 || cropTop > 0 || cropBottom > 0 }

    public init(opacity: Double = 1, scale: Double = 0.4, centerX: Double = 0.75, centerY: Double = 0.75, stretchX: Double = 1, stretchY: Double = 1,
                cropLeft: Double = 0, cropRight: Double = 0, cropTop: Double = 0, cropBottom: Double = 0) {
        self.cropLeft = min(max(cropLeft, 0), Self.maxCrop); self.cropRight = min(max(cropRight, 0), Self.maxCrop - self.cropLeft)
        self.cropTop = min(max(cropTop, 0), Self.maxCrop); self.cropBottom = min(max(cropBottom, 0), Self.maxCrop - self.cropTop)
        self.opacity = min(max(opacity, 0), 1)
        self.scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        self.centerX = min(max(centerX, 0), 1)
        self.centerY = min(max(centerY, 0), 1)
        self.stretchX = min(max(stretchX, Self.stretchRange.lowerBound), Self.stretchRange.upperBound)
        self.stretchY = min(max(stretchY, Self.stretchRange.lowerBound), Self.stretchRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey { case keyframes, opacity, scale, centerX, centerY, stretchX, stretchY, cropLeft, cropRight, cropTop, cropBottom }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(opacity: try c.decode(Double.self, forKey: .opacity), scale: try c.decode(Double.self, forKey: .scale),
                  centerX: try c.decode(Double.self, forKey: .centerX), centerY: try c.decode(Double.self, forKey: .centerY),
                  stretchX: try c.decodeIfPresent(Double.self, forKey: .stretchX) ?? 1, stretchY: try c.decodeIfPresent(Double.self, forKey: .stretchY) ?? 1,
                  cropLeft: try c.decodeIfPresent(Double.self, forKey: .cropLeft) ?? 0, cropRight: try c.decodeIfPresent(Double.self, forKey: .cropRight) ?? 0,
                  cropTop: try c.decodeIfPresent(Double.self, forKey: .cropTop) ?? 0, cropBottom: try c.decodeIfPresent(Double.self, forKey: .cropBottom) ?? 0)
        setMotion(try c.decodeIfPresent([Keyframe].self, forKey: .keyframes) ?? [])
    }
}

/// A piece of a video drawn on top of the base picture from a given time of the timeline (the second video track). The base
/// timeline is the sequence of `EditProject.cuts`; overlays sit above it at absolute times and never move the base. Sound is
/// off by default and can be turned on per overlay.
public struct OverlayClip: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var clipID: UUID
    /// Range of the source video that is shown.
    public var start: RationalTime
    public var end: RationalTime
    /// Where it starts on the full timeline (the one the editor draws, deleted ghost cuts included).
    public var timelineStart: RationalTime
    public var style: OverlayStyle
    public var isMuted: Bool
    public var volume: Double
    /// Which overlay lane it is on: 0 (just above the base) or 1 (above that, drawn on top). At most `EditProject.overlayLanes` lanes.
    public var lane: Int

    public init(id: UUID = UUID(), clipID: UUID, start: RationalTime, end: RationalTime, timelineStart: RationalTime,
                style: OverlayStyle = .default, isMuted: Bool = true, volume: Double = 1, lane: Int = 0) {
        self.id = id; self.clipID = clipID; self.start = start; self.end = end; self.timelineStart = timelineStart
        self.style = style; self.isMuted = isMuted; self.volume = volume; self.lane = lane
    }

    private enum CodingKeys: String, CodingKey { case id, clipID, start, end, timelineStart, style, isMuted, volume, lane }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); clipID = try c.decode(UUID.self, forKey: .clipID)
        start = try c.decode(RationalTime.self, forKey: .start); end = try c.decode(RationalTime.self, forKey: .end)
        timelineStart = try c.decode(RationalTime.self, forKey: .timelineStart)
        style = try c.decode(OverlayStyle.self, forKey: .style)
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? true
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        lane = try c.decodeIfPresent(Int.self, forKey: .lane) ?? 0     // projects saved before two lanes existed
    }

    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
    public var timelineEnd: CMTime { CMTimeAdd(timelineStart.cmTime, duration) }
    public var effectiveVolume: Double { isMuted ? 0 : volume }
}

extension EditProject {
    public var overlayList: [OverlayClip] { overlays ?? [] }

    /// A sticker and its optional sound are inserted as one edit, then remain
    /// individually editable on the existing lanes. Neither extends the shot.
    @discardableResult
    public mutating func addSticker(_ image: ClipRef, atTimeline time: CMTime, sound: AudioClip? = nil) throws -> UUID {
        guard time.isNumeric, let position = location(atTimeline: time), !cuts[position.index].isDeleted else {
            throw CoreError(tr("Move to a scene you kept to add a sticker.", "남긴 장면으로 이동한 뒤 스티커를 넣어 주세요."))
        }
        let range = timelineRange(ofCutAt: position.index)
        let end = CMTimeMinimum(range.end, timelineStart(ofCutAt: position.index + 1))
        let length = CMTimeMinimum(end - time, CMTimeMinimum(image.duration.cmTime, CMTime(value: 3, timescale: 1)))
        guard length.isNumeric, length.seconds >= 0.001 else { throw EditError.onBoundary }
        var next = self
        let id = try next.addOverlay(image, atTimeline: time, range: CMTimeRange(start: .zero, duration: length),
                                     style: OverlayStyle(opacity: 1, scale: 0.34, centerX: 0.5, centerY: 0.5))
        if var sound {
            guard sound.duration.isNumeric, sound.duration > .zero else { throw EditError.onBoundary }
            sound.kind = .effect
            sound.timelineStart = RationalTime(time)
            sound.end = RationalTime(CMTimeMinimum(sound.end.cmTime, sound.start.cmTime + length))
            try next.addAudio(sound)
        }
        self = next
        return id
    }

    /// Puts a whole video (or the range given) on the overlay track starting at timeline position `t`.
    @discardableResult
    public mutating func addOverlay(_ clip: ClipRef, atTimeline t: CMTime, range: CMTimeRange? = nil, style: OverlayStyle = .default) throws -> UUID {
        let span = range ?? CMTimeRange(start: .zero, duration: clip.duration.cmTime)
        let at = CMTimeMaximum(t, .zero)
        guard let lane = freeOverlayLane(for: CMTimeRange(start: at, duration: span.duration), excluding: nil, preferred: 0) else { throw EditError.laneFull }
        let overlay = OverlayClip(clipID: clip.id, start: RationalTime(span.start), end: RationalTime(span.end),
                                  timelineStart: RationalTime(at), style: style, lane: lane)
        if !clips.contains(where: { $0.id == clip.id }) { clips.append(clip) }
        overlays = overlayList + [overlay]
        touchModified()
        return overlay.id
    }

    /// Moves a base cut onto the overlay track at the place it had on the timeline; the base closes up where it was.
    @discardableResult
    public mutating func moveCutToOverlay(cutID: UUID, style: OverlayStyle = .default) throws -> UUID {
        guard let index = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        guard cuts.filter({ !$0.isDeleted }).count > 1 || cuts[index].isDeleted else { throw EditError.noKeptCuts }   // the base keeps one cut
        let cut = cuts[index]
        let at = timelineStart(ofCutAt: index)
        guard let lane = freeOverlayLane(for: CMTimeRange(start: at, duration: cut.duration), excluding: nil, preferred: 0) else { throw EditError.laneFull }
        let overlay = OverlayClip(clipID: cut.clipID, start: cut.start, end: cut.end, timelineStart: RationalTime(at), style: style,
                                  isMuted: true, volume: cut.volume, lane: lane)
        // the gap that was before the removed cut goes with the next cut so the rest of the base stays where it is
        if index + 1 < cuts.count, let gap = cut.gapBefore {
            let next = cuts[index + 1].gapBefore?.cmTime ?? .zero
            cuts[index + 1].gapBefore = RationalTime(CMTimeAdd(next, gap.cmTime))
        }
        cuts.remove(at: index)
        overlays = overlayList + [overlay]
        touchModified()
        return overlay.id
    }

    public mutating func setOverlayStyle(_ style: OverlayStyle, overlayID: UUID) throws {
        guard let i = overlayList.firstIndex(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        overlays![i].style = style
        touchModified()
    }

    public mutating func setOverlayAudio(muted: Bool, volume: Double? = nil, overlayID: UUID) throws {
        guard let i = overlayList.firstIndex(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        overlays![i].isMuted = muted
        if let volume { overlays![i].volume = min(max(volume, Cut.volumeRange.lowerBound), Cut.volumeRange.upperBound) }
        touchModified()
    }

    public mutating func moveOverlay(overlayID: UUID, toTimeline t: CMTime) throws {
        guard let i = overlayList.firstIndex(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        let at = CMTimeMaximum(t, .zero)
        // it stays in its lane if it fits there, else goes to the other lane; both full: the move is refused
        guard let lane = freeOverlayLane(for: CMTimeRange(start: at, duration: overlays![i].duration), excluding: overlayID, preferred: overlays![i].lane) else { throw EditError.laneFull }
        overlays![i].timelineStart = RationalTime(at)
        overlays![i].lane = lane
        touchModified()
    }

    /// Up to 3 lanes above the clip (videos and images drawn over the picture) and 4 below it (3 sounds + 1 subtitle).
    public static let overlayLanes = 3
    public static let audioLanes = 3

    /// A lane (0 ..< `overlayLanes`) where `range` does not overlap another overlay, `preferred` first; nil when every lane is taken there.
    public func freeOverlayLane(for range: CMTimeRange, excluding id: UUID?, preferred: Int?) -> Int? {
        let order = ([preferred].compactMap { $0 } + Array(0..<Self.overlayLanes)).filter { $0 >= 0 && $0 < Self.overlayLanes }
        for lane in order {
            let taken = overlayList.contains { $0.id != id && $0.lane == lane && CMTimeCompare($0.timelineStart.cmTime, range.end) < 0 && CMTimeCompare(range.start, $0.timelineEnd) < 0 }
            if !taken { return lane }
        }
        return nil
    }

    /// Trims the shown range of an overlay (source times); the other end stays.
    public mutating func trimOverlay(overlayID: UUID, start: CMTime? = nil, end: CMTime? = nil, clipDuration: CMTime) throws {
        guard let i = overlayList.firstIndex(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        var s = overlays![i].start.cmTime, e = overlays![i].end.cmTime
        let minimum = CMTime(value: 1, timescale: 30)
        if let start { s = CMTimeMaximum(.zero, CMTimeMinimum(start, CMTimeSubtract(e, minimum))) }
        if let end { e = CMTimeMinimum(clipDuration, CMTimeMaximum(end, CMTimeAdd(s, minimum))) }
        overlays![i].start = RationalTime(s); overlays![i].end = RationalTime(e)
        touchModified()
    }

    /// Trims an overlay from either side so that the picture that stays does not move on the timeline: cutting the start by `d`
    /// moves its start on the timeline by `d` too. `clipDuration` limits the end; at least one frame (1/30 s) remains.
    public mutating func trimOverlayEdge(overlayID: UUID, edge: Edge, bySeconds delta: Double, clipDuration: CMTime) throws {
        guard let i = overlayList.firstIndex(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        let minimum = 1.0 / 30
        var overlay = overlays![i]
        switch edge {
        case .start:
            let originalStart = overlay.start.seconds
            let newStart = min(max(originalStart + delta, originalStart - overlay.timelineStart.seconds, 0), overlay.end.seconds - minimum)
            let moved = newStart - originalStart
            overlay.start = RationalTime(CMTime(seconds: newStart, preferredTimescale: 600))
            overlay.timelineStart = RationalTime(CMTimeMaximum(CMTime(seconds: overlay.timelineStart.seconds + moved, preferredTimescale: 600), .zero))
        case .end:
            let newEnd = min(max(overlay.end.seconds + delta, overlay.start.seconds + minimum), clipDuration.seconds)
            overlay.end = RationalTime(CMTime(seconds: newEnd, preferredTimescale: 600))
        }
        // a longer overlay may now run into a neighbour of its lane: it moves to the other lane, or the trim is refused
        guard let lane = freeOverlayLane(for: CMTimeRange(start: overlay.timelineStart.cmTime, duration: overlay.duration), excluding: overlayID, preferred: overlay.lane) else { throw EditError.laneFull }
        overlay.lane = lane
        overlays![i] = overlay
        touchModified()
    }

    public mutating func removeOverlay(overlayID: UUID) throws {
        guard overlayList.contains(where: { $0.id == overlayID }) else { throw EditError.cutNotFound }
        overlays = overlayList.filter { $0.id != overlayID }
        if overlays?.isEmpty == true { overlays = nil }
        touchModified()
    }

    /// Where an overlay is shown in the OUTPUT: the base closes up over deleted cuts, so a timeline position maps through `keptTime`.
    public func outputStart(of overlay: OverlayClip) -> CMTime { keptTime(forTimeline: overlay.timelineStart.cmTime) }
}
