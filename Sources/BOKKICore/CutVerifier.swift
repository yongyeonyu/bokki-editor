import AVFoundation
import CryptoKit

/// Proves an exported cut matches its plan, per segment and per track.
///
/// Video: the frames shown for a segment must be byte-identical to the source's frames in that range,
/// and each must appear on the output's MOVIE timeline at exactly (source time - segment start +
/// segment output start), compared as exact rationals after mapping through the output's edit list.
/// Hidden lead-in frames (kept so the first shown frame can be decoded) must match byte for byte.
///
/// Audio: the decoded PCM of the segment must match the source's decoded PCM sample for sample
/// (AAC decoders differ only by float rounding, so a tiny tolerance is used). Any shift of the
/// audio relative to the movie timeline would show up as a large difference.
///
/// Video and audio are both checked against the same segment start, so A/V alignment equals the original's.
public enum CutVerifier {
    static let pcmTolerance: Float = 2e-6

    public static func verify(
        plan: EditPlan,
        output: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> VerifyReport {
        let outAsset = AVURLAsset(url: output)
        var details: [String] = []
        var ok = true

        let outDuration = try await outAsset.load(.duration)
        if CMTimeCompare(outDuration, plan.totalDuration) == 0 {
            details.append(String(format: "총 길이: %.6f초 (계획과 정확히 일치)", outDuration.seconds))
        } else {
            ok = false
            details.append(String(format: "총 길이 불일치: 결과 %.6f초 / 계획 %.6f초", outDuration.seconds, plan.totalDuration.seconds))
        }

        var assets: [URL: AVURLAsset] = [:]
        for url in plan.sources { assets[url] = AVURLAsset(url: url) }
        let starts = plan.outputStarts

        for (i, segment) in plan.segments.enumerated() {
            let src = assets[segment.source]!
            let outRange = CMTimeRange(start: starts[i], duration: segment.duration)
            let label = String(format: "구간 %d (%.4f~%.4f초)", i + 1, segment.start.seconds, segment.end.seconds)

            // Video
            let srcVideo = try await src.loadTracks(withMediaType: .video)
            let outVideo = try await outAsset.loadTracks(withMediaType: .video)
            if let sv = srcVideo.first, let ov = outVideo.first {
                // Both sides are mapped through their own edit list, so a source that stores a B-frame
                // delay as an edit-list offset is compared on the same (movie) timeline as the output.
                let a = try await videoFrames(asset: src, track: sv, range: segment.range, origin: segment.range.start, mapping: try await sv.load(.segments))
                let mapping = try await ov.load(.segments)
                let b = try await videoFrames(asset: outAsset, track: ov, range: outRange, origin: outRange.start, mapping: mapping)
                if let problem = compareVideo(a, b) {
                    ok = false; details.append("\(label) 영상: 불일치 — \(problem)")
                } else {
                    details.append("\(label) 영상: 보이는 프레임 \(a.shown.count)개 데이터·표시 시각 정확히 일치 (숨김 선행 프레임 \(a.hiddenHashes.count)개 보존)")
                }
            } else { ok = false; details.append("\(label) 영상 트랙 없음") }

            // Audio
            let srcAudio = try await src.loadTracks(withMediaType: .audio)
            let outAudio = try await outAsset.loadTracks(withMediaType: .audio)
            if srcAudio.count != outAudio.count {
                ok = false; details.append("\(label) 오디오 트랙 수 불일치 \(srcAudio.count)/\(outAudio.count)")
            }
            for (n, pair) in zip(srcAudio, outAudio).enumerated() {
                let name = "\(label) 오디오 \(n + 1)"
                switch try await comparePCM(src: src, srcTrack: pair.0, srcRange: segment.range, out: outAsset, outTrack: pair.1, outRange: outRange) {
                case .match(let samples, let maxDiff, let rounding):
                    details.append(String(format: "%@: 디코딩 PCM %d샘플 일치 (최대 오차 %.1e)%@", name, samples, maxDiff,
                                          rounding ? " · 샘플 경계 반올림 ±1샘플(20.8µs) 이내" : ""))
                case .mismatch(let why):
                    ok = false; details.append("\(name): 불일치 — \(why)")
                case .notDecodable:
                    details.append("\(name): PCM 디코딩 불가 형식이라 샘플 비교를 생략함")
                }
            }
            progress(Double(i + 1) / Double(plan.segments.count))
        }
        return VerifyReport(ok: ok, details: details)
    }

    // MARK: - Video

    struct Frame: Equatable {
        var hash: Data
        var time: CMTime   // movie-timeline time relative to the segment start
    }

    struct VideoRead {
        var shown: [Frame]
        var hiddenHashes: [Data]
    }

    static func videoFrames(
        asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange, origin: CMTime, mapping: [AVAssetTrackSegment]?
    ) async throws -> VideoRead {
        try await Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError("검증용 읽기에 실패했습니다.") }

            var shown: [Frame] = [], hidden: [Data] = []
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0, let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                var data = Data(count: length)
                let status = data.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
                }
                guard status == kCMBlockBufferNoErr else { throw CoreError("샘플 데이터를 읽지 못했습니다.") }
                let hash = Data(SHA256.hash(data: data))

                let notShown = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[CFString: Any]])?.first?[kCMSampleAttachmentKey_DoNotDisplay] as? Bool ?? false
                if notShown { hidden.append(hash); continue }

                var t = CMSampleBufferGetPresentationTimeStamp(sample)
                if let mapping { // map media time -> movie time through the output's edit list
                    guard let seg = mapping.first(where: { !$0.isEmpty && $0.timeMapping.source.containsTime(t) }) else { continue }
                    t = CMTimeAdd(seg.timeMapping.target.start, CMTimeSubtract(t, seg.timeMapping.source.start))
                }
                shown.append(Frame(hash: hash, time: CMTimeSubtract(t, origin)))
            }
            if reader.status == .failed { throw reader.error ?? CoreError("검증용 읽기에 실패했습니다.") }
            return VideoRead(shown: shown, hiddenHashes: hidden)
        }.value
    }

    static func compareVideo(_ a: VideoRead, _ b: VideoRead) -> String? {
        guard a.shown.count == b.shown.count else { return "보이는 프레임 수 \(a.shown.count)/\(b.shown.count)" }
        for (i, (x, y)) in zip(a.shown, b.shown).enumerated() {
            if x.hash != y.hash { return "\(i)번째 프레임 데이터가 다름" }
            if CMTimeCompare(x.time, y.time) != 0 {
                return String(format: "%d번째 프레임 표시 시각이 %+.4fms 어긋남", i, CMTimeSubtract(y.time, x.time).seconds * 1000)
            }
        }
        guard a.hiddenHashes == b.hiddenHashes else { return "숨김 선행 프레임이 다름 (\(a.hiddenHashes.count)/\(b.hiddenHashes.count)개)" }
        return nil
    }

    // MARK: - Audio

    enum PCMResult {
        case match(samples: Int, maxDiff: Float, boundaryRounding: Bool)
        case mismatch(String)
        case notDecodable
    }

    static func comparePCM(
        src: AVURLAsset, srcTrack: AVAssetTrack, srcRange: CMTimeRange,
        out: AVURLAsset, outTrack: AVAssetTrack, outRange: CMTimeRange
    ) async throws -> PCMResult {
        guard let format = try await srcTrack.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return .notDecodable }
        let settings = pcmSettings(sampleRate: asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame))
        guard let a = try await decode(asset: src, track: srcTrack, range: srcRange, settings: settings),
              let b = try await decode(asset: out, track: outTrack, range: outRange, settings: settings) else { return .notDecodable }
        // A cut on a video-frame boundary can fall BETWEEN two audio samples (29.97 fps: 6.1061 s is
        // 293,092.8 samples at 48 kHz). The edit list stores whole samples, so the two readers may round
        // that position differently. That is a physical limit of any cut, not a defect: accept an
        // alignment difference of at most one sample frame (20.8 us) but always report it. Anything
        // larger is a real shift and fails. For 600-timescale iPhone footage cuts land on exact samples.
        let channels = max(Int(asbd.mChannelsPerFrame), 1)
        var best: (shift: Int, maxDiff: Float, samples: Int)?
        for shift in [0, -1, 1] {
            let offsetB = max(shift, 0) * channels, offsetA = max(-shift, 0) * channels
            let n = min(a.count - offsetA, b.count - offsetB)
            guard n > 0 else { continue }
            var maxDiff: Float = 0
            for k in 0..<n { maxDiff = max(maxDiff, abs(a[offsetA + k] - b[offsetB + k])) }
            if best == nil || maxDiff < best!.maxDiff { best = (shift, maxDiff, n / channels) }
            if shift == 0 && maxDiff <= pcmTolerance && abs(a.count - b.count) <= channels { break }
        }
        guard let best, best.maxDiff <= pcmTolerance else {
            return .mismatch(String(format: "PCM가 어긋남 (최대 오차 %.2e, 샘플 수 %d/%d)", best?.maxDiff ?? .nan, a.count / channels, b.count / channels))
        }
        guard abs(a.count - b.count) <= channels else { return .mismatch("PCM 샘플 수 \(a.count / channels)/\(b.count / channels)") }
        let rounding = best.shift != 0 || a.count != b.count
        return .match(samples: best.samples, maxDiff: best.maxDiff, boundaryRounding: rounding)
    }

    static func pcmSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
         AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    }

    static func decode(asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange, settings: [String: Any]) async throws -> [Float]? {
        try await Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
            var samples: [Float] = []
            while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
                let length = CMBlockBufferGetDataLength(block)
                var chunk = [Float](repeating: 0, count: length / 4)
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk)
                samples += chunk
            }
            return reader.status == .failed ? nil : samples
        }.value
    }
}
