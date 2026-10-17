import AVFoundation

/// Turns a composed asset (slow-motion from Photos, or any `AVComposition`) into one ordinary movie file, so it can be
/// cut like any other video. The retiming Photos applies (the slow part) is baked into the sample times.
/// A pass-through export keeps every frame untouched; only if that is impossible is the movie re-encoded at the highest quality.
public enum Flattener {
    public struct Result: Sendable {
        public var url: URL
        /// True when the pictures had to be re-encoded.
        public var reencoded: Bool
    }

    public static func flatten(_ asset: AVAsset, to url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let staged = url.deletingPathExtension().appendingPathExtension("staged.mov")
        defer { try? FileManager.default.removeItem(at: staged) }
        let first = try await flattenOnce(asset, to: staged, progress: progress)
        // Slow-motion keeps its (slowed) sound as pieces played at other rates. Those cannot be cut and joined like normal
        // sound, so the sound is written once as ordinary AAC and put back with the untouched pictures.
        guard try await hasRateScaledAudio(AVURLAsset(url: first.url)) else {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: first.url, to: url)
            return Result(url: url, reencoded: first.reencoded)
        }
        let staged2 = url.deletingPathExtension().appendingPathExtension("audio.mov")
        defer { try? FileManager.default.removeItem(at: staged2) }
        let flat = AVURLAsset(url: first.url)
        let duration = try await flat.load(.duration)
        try await Renderer.renderAudio(asset: flat, range: CMTimeRange(start: .zero, duration: duration), volume: 1, to: staged2)
        try await remux(video: flat, audio: AVURLAsset(url: staged2), to: url)
        return Result(url: url, reencoded: first.reencoded)
    }

    /// True when some piece of the first audio track plays at a rate other than 1 (the signature of slow-motion sound).
    static func hasRateScaledAudio(_ asset: AVAsset) async throws -> Bool {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return false }
        for segment in try await track.load(.segments) where !segment.isEmpty {
            let a = segment.timeMapping.source.duration.seconds, b = segment.timeMapping.target.duration.seconds
            if b > 0, abs(a / b - 1) > 0.002 { return true }
        }
        return false
    }

    /// Pictures from `video`, sound from `audio`, written without re-encoding either.
    static func remux(video: AVAsset, audio: AVAsset, to url: URL) async throws {
        guard let videoTrack = try await video.loadTracks(withMediaType: .video).first else { throw CoreError(tr("No video track.", "영상 트랙이 없습니다.")) }
        let composition = AVMutableComposition()
        guard let cv = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CoreError(tr("Couldn't prepare the video.", "영상을 준비하지 못했습니다.")) }
        let duration = try await video.load(.duration)
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
        cv.preferredTransform = try await videoTrack.load(.preferredTransform)
        cv.naturalTimeScale = try await videoTrack.load(.naturalTimeScale)
        if let audioTrack = try await audio.loadTracks(withMediaType: .audio).first, let ca = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let available = try await audioTrack.load(.timeRange).duration
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(duration, available)), of: audioTrack, at: .zero)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { throw CoreError(tr("Couldn't create the export session.", "내보내기 세션을 만들 수 없습니다.")) }
        try? FileManager.default.removeItem(at: url)
        try await CutExporter.runExport(session, to: url, as: .mov, progress: { _ in })
    }

    static func flattenOnce(_ asset: AVAsset, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Result {
        var lastError: Error = CoreError(tr("The video couldn't be prepared for editing.", "편집할 영상을 준비하지 못했습니다."))
        for (preset, reencoded) in [(AVAssetExportPresetPassthrough, false), (AVAssetExportPresetHEVCHighestQuality, true), (AVAssetExportPresetHighestQuality, true)] {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            do {
                try? FileManager.default.removeItem(at: url)
                try await CutExporter.runExport(session, to: url, as: .mov, progress: progress)
                let check = AVURLAsset(url: url)
                if try await check.loadTracks(withMediaType: .video).first != nil { return Result(url: url, reencoded: reencoded) }
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: url)
                if error is CancellationError { throw error }
            }
        }
        throw lastError
    }
}
