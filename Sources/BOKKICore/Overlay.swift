import CoreMedia
import Foundation

/// How an overlay is drawn over the base picture: opacity, size (fraction of the frame's width) and where its centre sits
/// (fractions of the frame, 0 = left / top, 1 = right / bottom).
public struct OverlayStyle: Codable, Hashable, Sendable {
    public static let scaleRange = 0.1...1.0
    public static let `default` = OverlayStyle(opacity: 1, scale: 0.4, centerX: 0.75, centerY: 0.75)

    public var opacity: Double
    public var scale: Double
    public var centerX: Double
    public var centerY: Double

    public init(opacity: Double = 1, scale: Double = 0.4, centerX: Double = 0.75, centerY: Double = 0.75) {
        self.opacity = min(max(opacity, 0), 1)
        self.scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        self.centerX = min(max(centerX, 0), 1)
        self.centerY = min(max(centerY, 0), 1)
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

    public init(id: UUID = UUID(), clipID: UUID, start: RationalTime, end: RationalTime, timelineStart: RationalTime,
                style: OverlayStyle = .default, isMuted: Bool = true, volume: Double = 1) {
        self.id = id; self.clipID = clipID; self.start = start; self.end = end; self.timelineStart = timelineStart
        self.style = style; self.isMuted = isMuted; self.volume = volume
    }

    public var duration: CMTime { CMTimeSubtract(end.cmTime, start.cmTime) }
    public var timelineEnd: CMTime { CMTimeAdd(timelineStart.cmTime, duration) }
    public var effectiveVolume: Double { isMuted ? 0 : volume }
}

extension EditProject {
    public var overlayList: [OverlayClip] { overlays ?? [] }

    /// Puts a whole video (or the range given) on the overlay track starting at timeline position `t`.
    @discardableResult
    public mutating func addOverlay(_ clip: ClipRef, atTimeline t: CMTime, range: CMTimeRange? = nil, style: OverlayStyle = .default) -> UUID {
        let span = range ?? CMTimeRange(start: .zero, duration: clip.duration.cmTime)
        let overlay = OverlayClip(clipID: clip.id, start: RationalTime(span.start), end: RationalTime(span.end),
                                  timelineStart: RationalTime(CMTimeMaximum(t, .zero)), style: style)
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
        let overlay = OverlayClip(clipID: cut.clipID, start: cut.start, end: cut.end, timelineStart: RationalTime(at), style: style,
                                  isMuted: true, volume: cut.volume)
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
        overlays![i].timelineStart = RationalTime(CMTimeMaximum(t, .zero))
        touchModified()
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
            let newStart = min(max(originalStart + delta, 0), overlay.end.seconds - minimum)
            let moved = newStart - originalStart
            overlay.start = RationalTime(CMTime(seconds: newStart, preferredTimescale: 600))
            overlay.timelineStart = RationalTime(CMTimeMaximum(CMTime(seconds: overlay.timelineStart.seconds + moved, preferredTimescale: 600), .zero))
        case .end:
            let newEnd = min(max(overlay.end.seconds + delta, overlay.start.seconds + minimum), clipDuration.seconds)
            overlay.end = RationalTime(CMTime(seconds: newEnd, preferredTimescale: 600))
        }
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
