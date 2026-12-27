import AVFoundation
import Darwin
import CryptoKit

/// Only trust a grid built from an unchanged regular local file. An external volume
/// with coarse timestamps can miss a same-size rewrite, so keep rescanning there.
private struct GridFileVersion: Equatable, Sendable {
    let url: URL
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified, changed: Int
    let modifiedNS, changedNS: Int

    init?(_ url: URL) {
        guard url.isFileURL else { return nil }
        var file = stat(), volume = statfs()
        let eligible = url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path, lstat(path, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
                  statfs(path, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return false }
            return withUnsafeBytes(of: volume.f_fstypename) { $0.starts(with: "apfs\0".utf8) }
        }
        guard eligible else { return nil }
        self.url = url
        device = file.st_dev
        inode = file.st_ino
        size = file.st_size
        modified = file.st_mtimespec.tv_sec
        modifiedNS = file.st_mtimespec.tv_nsec
        changed = file.st_ctimespec.tv_sec
        changedNS = file.st_ctimespec.tv_nsec
    }
}

/// Movie edit lists usually have disjoint, ascending media ranges. Repeated or
/// out-of-order edits retain the original first-match rule, including gaps.
struct MediaEditIndex: Sendable {
    let edits: [CMTimeMapping]
    private let ordered: Bool

    init(_ edits: [CMTimeMapping]) {
        self.edits = edits
        ordered = edits.allSatisfy { $0.source.start.isNumeric && $0.source.end.isNumeric && $0.source.isValid }
            && zip(edits, edits.dropFirst()).allSatisfy { $0.source.end <= $1.source.start }
    }

    init(segments: [AVAssetTrackSegment]) {
        self.init(segments.compactMap { $0.isEmpty ? nil : $0.timeMapping })
    }

    func movieTime(_ time: CMTime) -> CMTime? {
        let edit: CMTimeMapping
        if ordered && edits.count > 1 {
            var lo = 0, hi = edits.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if edits[mid].source.end <= time { lo = mid + 1 } else { hi = mid }
            }
            guard lo < edits.count, edits[lo].source.containsTime(time) else { return nil }
            edit = edits[lo]
        } else {
            guard let first = edits.first(where: { $0.source.containsTime(time) }) else { return nil }
            edit = first
        }
        return CMTimeAdd(edit.target.start, CMTimeSubtract(time, edit.source.start))
    }
}

/// The presentation times of every displayed video frame of one file. Cut points must sit on this
/// grid: the engine keeps whole frames only, so a cut between two frames is exact and lossless.
public struct FrameGrid: Sendable {
    private var version: GridFileVersion?

    func matchesFile(_ url: URL) -> Bool {
        guard let version, version.url == url else { return false }
        return version == GridFileVersion(url)
    }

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
    public let isVariableRate: Bool

    // The grid is immutable. All cuts of this source share the same interval distribution.
    private static func variableRate(_ times: [CMTime]) -> Bool {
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
        self.isVariableRate = Self.variableRate(times)
    }

    public static func load(_ url: URL) async throws -> FrameGrid {
        let before = GridFileVersion(url)
        var grid = try await load(AVURLAsset(url: url), name: url.lastPathComponent)
        if let before, before == GridFileVersion(url) { grid.version = before }
        return grid
    }

    public static func load(_ asset: AVAsset, name: String = "") async throws -> FrameGrid {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CoreError(tr("No video track in \(name)", "영상 트랙이 없습니다: \(name)"))
        }
        let end = try await track.load(.timeRange).end
        // Cut ranges are movie times; samples carry media times. A leading edit (iPhone files often start the
        // picture 25 ms in) shifts one against the other, so every time is mapped through the edit list.
        let edits = MediaEditIndex(segments: try await track.load(.segments))
        let audioRange = try await soundRange(of: asset)
        return try await Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the frame list.", "프레임 목록을 읽을 수 없습니다.")) }
            var sync: [CMTime] = []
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
                    if !edits.edits.isEmpty {
                        guard let mapped = edits.movieTime(pts) else { continue }
                        pts = mapped
                    }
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
            return FrameGrid(times: display.map { decodeOrder[$0].pts }, syncTimes: sync.sorted(by: order), cleanSyncTimes: clean.sorted(by: order),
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

    /// The time lists are sorted by presentation time. Compare rational times directly, including equal
    /// timestamps with different timescales. An upper bound skips every frame exactly at the target.
    private static func bound(_ list: [CMTime], _ t: CMTime, upper: Bool = false) -> Int {
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            let cmp = CMTimeCompare(list[mid], t)
            if cmp < 0 || (upper && cmp == 0) { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Include both cut edges. Equal presentation times are one step, even across timescales.
    public func restorationBoundaries(in range: CMTimeRange) -> [CMTime] {
        guard range.start.isNumeric, range.end.isNumeric, range.start < range.end else { return [] }
        let lo = Self.bound(times, range.start, upper: true)
        let hi = Self.bound(times, range.end)
        var edges = [range.start]
        edges.reserveCapacity(hi - lo + 2)
        for time in times[lo..<hi] where edges.last != time { edges.append(time) }
        edges.append(range.end)
        return edges
    }

    func containsFrame(at t: CMTime) -> Bool {
        let i = Self.bound(times, t)
        return i < times.count && CMTimeCompare(times[i], t) == 0
    }

    /// Half-open source range. The slice keeps its original indices.
    func frameTimes(in range: CMTimeRange) -> ArraySlice<CMTime> {
        guard range.isValid, !range.isEmpty else { return times[0..<0] }
        let start = Self.bound(times, range.start)
        let end = Self.bound(times, range.end)
        return times[start..<max(start, end)]
    }

    func cleanSync(atOrAfter t: CMTime) -> CMTime? {
        let i = Self.bound(cleanSyncTimes, t)
        return i < cleanSyncTimes.count ? cleanSyncTimes[i] : nil
    }

    /// True when a copy may end at `t` without keeping a later frame (see `cleanEndTimes`); the track's end always can.
    public func isCleanEnd(_ t: CMTime) -> Bool {
        guard let ends = cleanEndTimes, CMTimeCompare(t, end) < 0, let last = times.last, CMTimeCompare(t, last) <= 0 else { return true }
        let i = Self.bound(ends, t)
        return i < ends.count && CMTimeCompare(ends[i], t) == 0
    }

    /// The latest clean end in (after, t], if any.
    public func cleanEnd(atOrBefore t: CMTime, after: CMTime) -> CMTime? {
        guard let ends = cleanEndTimes else { return t }
        let i = Self.bound(ends, t, upper: true)
        return i > 0 && CMTimeCompare(ends[i - 1], after) > 0 ? ends[i - 1] : nil
    }

    /// Start time of the first frame at or after `t` (a cut-in lands here). `end` if `t` is past the last frame.
    public func ceil(_ t: CMTime) -> CMTime {
        let lo = Self.bound(times, t)
        return lo < times.count ? times[lo] : end
    }

    /// Start time of the last frame at or before `t`. Zero-length grids return `.zero`.
    public func floor(_ t: CMTime) -> CMTime {
        let lo = Self.bound(times, t, upper: true)
        return lo > 0 ? times[lo - 1] : (times.first ?? .zero)
    }

    /// The frame boundary closest to `t`. Used to snap a playhead position before splitting.
    public func nearest(_ t: CMTime) -> CMTime {
        let a = floor(t), b = ceil(t)
        return CMTimeCompare(CMTimeSubtract(t, a), CMTimeSubtract(b, t)) <= 0 ? a : b
    }
}


extension FrameGrid {
    /// The six movies in the walkthrough are immutable. Entries contain sync and clean-end
    /// frame numbers measured with load(_:). The digest is over the complete movie.
    private static let practiceFrames: [String: (sync: [Int], ends: [Int])] = [
        "d6a47762d7e64c384d7483aa088c7cc1c8f81812e899a7232a3c2c94bf7e096d":
            ([0, 80], [0, 1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 45, 49, 53, 57, 61, 65, 69, 73, 77, 80, 81, 85, 89, 93, 97, 101, 105, 109, 113, 117]),
        "45eb43051ac8ed70fbae8113986a626e4a06207681c21396f913550ad07575d7":
            ([0], [0, 1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 43, 47, 51, 55, 59, 63, 65, 69, 73, 77, 81, 83, 87, 91, 95, 99, 103, 107, 111, 115, 119]),
        "653d16d3987f9654dffc8b7fd89551fe9985a4b8097909b108333783ac8344a2":
            ([0], [0, 1, 2, 4, 8, 10, 14, 18, 22, 26, 30, 34, 38, 42, 46, 50, 54, 58, 62, 66, 70, 74, 78, 82, 86, 90, 94, 98, 101, 105, 109, 113, 117]),
        "fab4fbd0e3804c3376f12618e9e02c93ac735cf196bd81319e0adc2655ec8572":
            ([0], [0, 1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 45, 49, 53, 57, 61, 63, 65, 67, 71, 75, 77, 79, 83, 87, 90, 94, 98, 102, 106, 110, 114, 118]),
        "5c61142fec89dd44b453bf93158f662b1ea33223172d4e6b0d81e9e7e5e3bfa5":
            ([0], [0, 1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 44, 46, 50, 54, 58, 60, 63, 66, 70, 74, 78, 80, 82, 86, 90, 94, 98, 102, 106, 110, 112, 114, 116, 118]),
        "f9449c9e21b371e7aa97fb0725e9967c912067690456a12799e8fdb68295d9c1":
            ([0], [0, 1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 45, 47, 49, 51, 55, 59, 63, 67, 71, 75, 79, 83, 87, 91, 95, 99, 103, 107, 111, 115, 119])
    ]

    /// Caller restricts this path to bundled practice videos. A replaced file falls back to
    /// a normal scan. Export still checks the file version and uses its normal verifier.
    public static func loadPracticeMovie(_ url: URL) async throws -> FrameGrid {
        let before = GridFileVersion(url)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try Task.checkCancellation()
        guard let marks = practiceFrames[digest], before == GridFileVersion(url) else {
            return try await load(url)
        }
        func frame(_ index: Int) -> CMTime { CMTime(value: Int64(index * 512), timescale: 12288) }
        let sync = marks.sync.map(frame)
        var grid = FrameGrid(times: (0..<121).map(frame), syncTimes: sync, cleanSyncTimes: sync,
                             cleanEndTimes: marks.ends.map(frame), hasReordering: true,
                             end: CMTime(value: 484000, timescale: 96000),
                             audioRange: CMTimeRange(start: .zero, end: CMTime(value: 485376, timescale: 96000)))
        grid.version = before
        return grid
    }
}
