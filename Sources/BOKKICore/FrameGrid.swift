import AVFoundation

/// The presentation times of every displayed video frame of one file. Cut points must sit on this
/// grid: the engine keeps whole frames only, so a cut between two frames is exact and lossless.
public struct FrameGrid: Sendable {
    public let times: [CMTime]
    /// Presentation times of the key (sync) frames: the only places a copy can start without hidden lead-in frames.
    public let syncTimes: [CMTime]
    /// True when frames are stored out of display order (B-frames). Such sources are not spliced with re-encoded video.
    public let hasReordering: Bool
    /// End of the last frame (the video track's end).
    public let end: CMTime

    public var count: Int { times.count }

    public static func load(_ url: URL) async throws -> FrameGrid {
        try await load(AVURLAsset(url: url), name: url.lastPathComponent)
    }

    public static func load(_ asset: AVAsset, name: String = "") async throws -> FrameGrid {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CoreError(tr("No video track in \(name)", "영상 트랙이 없습니다: \(name)"))
        }
        let end = try await track.load(.timeRange).end
        return try await Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the frame list.", "프레임 목록을 읽을 수 없습니다.")) }
            var times: [CMTime] = [], sync: [CMTime] = []
            var reordered = false
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                let attachments = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
                let notDisplayed = attachments?[kCMSampleAttachmentKey_DoNotDisplay] as? Bool ?? false
                let notSync = attachments?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
                if !notDisplayed {
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    let dts = CMSampleBufferGetDecodeTimeStamp(sample)
                    if dts.isValid, CMTimeCompare(dts, pts) != 0 { reordered = true }
                    times.append(pts)
                    if !notSync { sync.append(pts) }
                }
            }
            if reader.status == .failed { throw reader.error ?? CoreError(tr("Couldn't read the frame list.", "프레임 목록을 읽을 수 없습니다.")) }
            let order: (CMTime, CMTime) -> Bool = { CMTimeCompare($0, $1) < 0 }
            return FrameGrid(times: times.sorted(by: order), syncTimes: sync.sorted(by: order), hasReordering: reordered, end: end)
        }.value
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
