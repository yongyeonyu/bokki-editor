import AVFoundation

/// The presentation times of every displayed video frame of one file. Cut points must sit on this
/// grid: the engine keeps whole frames only, so a cut between two frames is exact and lossless.
public struct FrameGrid: Sendable {
    public let times: [CMTime]
    /// Presentation times of the key (sync) frames: the only places a copy can start without hidden lead-in frames.
    public let syncTimes: [CMTime]
    /// The key frames a copy can start at without dragging in frames that come before it on the timeline: a key frame
    /// that other frames are displayed before, but decoded after (an open GOP, typical for HEVC from iPhones), would pull
    /// those frames into the copy, where they stay hidden and so keep deleted footage in the file.
    public let cleanSyncTimes: [CMTime]
    /// The frame times a copy can END at (exclusive) without storing a later frame: every frame shown before it is decoded
    /// before every frame shown from it on. With B-frames, a cut that ends inside a reorder group needs the later P-frame the
    /// group refers to, which the copy then keeps as a hidden frame: deleted footage left in the file. Nil: every boundary.
    public let cleanEndTimes: [CMTime]?
    /// True when frames are stored out of display order (B-frames). Such sources are not spliced with re-encoded video.
    public let hasReordering: Bool
    /// End of the last frame (the video track's end).
    public let end: CMTime
    /// Where the first audio track really has sound on the movie timeline (nil for silent files). A screen
    /// recording's sound can end long before its picture does.
    public let audioRange: CMTimeRange?
    public var hasAudio: Bool { audioRange != nil }

    public var count: Int { times.count }

    /// True when the frame intervals are not uniform (slow-motion and other retimed footage). Copies from such a source
    /// can carry frames of the previous GOP along, so cuts in them are re-encoded instead.
    /// A camera that drops or doubles a frame now and then keeps its frame rate: only when more than 2 % of the intervals
    /// (and at least 4) are more than 25 % away from the typical one is the footage variable-rate. A single long interval
    /// used to be enough, which sent every later cut of an ordinary 60 fps clip to a full re-encode.
    public var isVariableRate: Bool {
        guard times.count > 30 else { return false }
        var intervals: [Double] = []
        intervals.reserveCapacity(times.count)
        for (a, b) in zip(times, times.dropFirst()) {
            let d = b.seconds - a.seconds
            if d > 0.0001 { intervals.append(d) }
        }
        guard intervals.count > 30 else { return false }
        let typical = intervals.sorted()[intervals.count / 2]
        let off = intervals.reduce(0) { $0 + (abs($1 - typical) > typical * 0.25 ? 1 : 0) }
        return off > max(3, intervals.count / 50)
    }

    init(times: [CMTime], syncTimes: [CMTime], cleanSyncTimes: [CMTime]? = nil, cleanEndTimes: [CMTime]? = nil, hasReordering: Bool, end: CMTime,
         audioRange: CMTimeRange? = CMTimeRange(start: .zero, duration: CMTime(value: 1_000_000, timescale: 1))) {
        self.times = times; self.syncTimes = syncTimes; self.cleanSyncTimes = cleanSyncTimes ?? syncTimes; self.cleanEndTimes = cleanEndTimes
        self.hasReordering = hasReordering; self.end = end; self.audioRange = audioRange
    }

    public static func load(_ url: URL) async throws -> FrameGrid {
        try await load(AVURLAsset(url: url), name: url.lastPathComponent)
    }

    public static func load(_ asset: AVAsset, name: String = "") async throws -> FrameGrid {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CoreError(tr("No video track in \(name)", "영상 트랙이 없습니다: \(name)"))
        }
        let end = try await track.load(.timeRange).end
        // Cut ranges are movie times; samples carry media times. A leading edit (iPhone files often start the
        // picture 25 ms in) shifts one against the other, so every time is mapped through the edit list.
        let edits = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping)
        let audioRange = try await soundRange(of: asset)
        return try await Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the frame list.", "프레임 목록을 읽을 수 없습니다.")) }
            var times: [CMTime] = [], sync: [CMTime] = []
            var decodeOrder: [(pts: CMTime, sync: Bool)] = []
            var reordered = false
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                let attachments = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
                let notDisplayed = attachments?[kCMSampleAttachmentKey_DoNotDisplay] as? Bool ?? false
                let notSync = attachments?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
                if !notDisplayed {
                    var pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    let dts = CMSampleBufferGetDecodeTimeStamp(sample)
                    if dts.isValid, CMTimeCompare(dts, pts) != 0 { reordered = true }
                    if !edits.isEmpty {
                        guard let edit = edits.first(where: { $0.source.containsTime(pts) }) else { continue }   // trimmed away by the edit list
                        pts = CMTimeAdd(edit.target.start, CMTimeSubtract(pts, edit.source.start))
                    }
                    times.append(pts)
                    decodeOrder.append((pts, !notSync))
                    if !notSync { sync.append(pts) }
                }
            }
            if reader.status == .failed { throw reader.error ?? CoreError(tr("Couldn't read the frame list.", "프레임 목록을 읽을 수 없습니다.")) }
            // a key frame is clean when no frame displayed before it is decoded after it (no leading pictures): one pass
            // from the end, keeping the earliest display time decoded later (all-intra footage made this quadratic)
            var clean: [CMTime] = []
            var earliestLater = CMTime.positiveInfinity
            for frame in decodeOrder.reversed() {
                if frame.sync, CMTimeCompare(earliestLater, frame.pts) >= 0 { clean.append(frame.pts) }
                if CMTimeCompare(frame.pts, earliestLater) < 0 { earliestLater = frame.pts }
            }
            let order: (CMTime, CMTime) -> Bool = { CMTimeCompare($0, $1) < 0 }
            // clean ends: in display order, every frame before the boundary is decoded before every frame from it on
            // (the latest decode position so far is below the earliest one still to come)
            let display = decodeOrder.indices.sorted { CMTimeCompare(decodeOrder[$0].pts, decodeOrder[$1].pts) < 0 }
            var laterMinimum = [Int](repeating: Int.max, count: display.count + 1)
            for k in stride(from: display.count - 1, through: 0, by: -1) { laterMinimum[k] = min(laterMinimum[k + 1], display[k]) }
            var cleanEnds: [CMTime] = [], earlierMaximum = -1
            for (k, index) in display.enumerated() {
                if earlierMaximum < laterMinimum[k] { cleanEnds.append(decodeOrder[index].pts) }
                earlierMaximum = max(earlierMaximum, index)
            }
            return FrameGrid(times: times.sorted(by: order), syncTimes: sync.sorted(by: order), cleanSyncTimes: clean.sorted(by: order),
                             cleanEndTimes: reordered ? cleanEnds : nil,
                             hasReordering: reordered, end: end, audioRange: audioRange)
        }.value
    }

    /// The movie-timeline span in which the first audio track has sound, from its edit list; nil without audio.
    public static func soundRange(of asset: AVAsset) async throws -> CMTimeRange? {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let mapped = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
        if let first = mapped.first, let last = mapped.last { return CMTimeRange(start: first.start, end: last.end) }
        return try await track.load(.timeRange)
    }

    /// True when a copy may end at `t` without keeping a later frame (see `cleanEndTimes`); the track's end always can.
    public func isCleanEnd(_ t: CMTime) -> Bool {
        guard let ends = cleanEndTimes, CMTimeCompare(t, end) < 0, let last = times.last, CMTimeCompare(t, last) <= 0 else { return true }
        return ends.contains { CMTimeCompare($0, t) == 0 }
    }

    /// The latest clean end in (after, t], if any.
    public func cleanEnd(atOrBefore t: CMTime, after: CMTime) -> CMTime? {
        guard let ends = cleanEndTimes else { return t }
        return ends.last { CMTimeCompare($0, t) <= 0 && CMTimeCompare($0, after) > 0 }
    }

    /// Start time of the first frame at or after `t` (a cut-in lands here). `end` if `t` is past the last frame.
    public func ceil(_ t: CMTime) -> CMTime {
        var lo = 0, hi = times.count
        while lo < hi { let mid = (lo + hi) / 2; if CMTimeCompare(times[mid], t) < 0 { lo = mid + 1 } else { hi = mid } }
        return lo < times.count ? times[lo] : end
    }

    /// Start time of the last frame at or before `t`. Zero-length grids return `.zero`.
    public func floor(_ t: CMTime) -> CMTime {
        var lo = 0, hi = times.count
        while lo < hi { let mid = (lo + hi) / 2; if CMTimeCompare(times[mid], t) <= 0 { lo = mid + 1 } else { hi = mid } }
        return lo > 0 ? times[lo - 1] : (times.first ?? .zero)
    }

    /// The frame boundary closest to `t`. Used to snap a playhead position before splitting.
    public func nearest(_ t: CMTime) -> CMTime {
        let a = floor(t), b = ceil(t)
        return CMTimeCompare(CMTimeSubtract(t, a), CMTimeSubtract(b, t)) <= 0 ? a : b
    }
}
