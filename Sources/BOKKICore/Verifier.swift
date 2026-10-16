import AVFoundation
import CryptoKit

/// Proves a stream copy is lossless AND in sync. For every video/audio track it compares, between
/// source and output:
///   - the compressed payload of every packet (SHA-256) and the packet-size sequence,
///   - the exact presentation time, decode time and duration of every packet (rational equality),
///   - the edit list (track segments), and
///   - the audio-to-video start offset.
/// Timestamps are compared as exact rationals, so even a one-tick shift is reported.
public enum Verifier {
    public static func verify(
        source: URL,
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> VerifyReport {
        let src = AVURLAsset(url: source)
        let dst = AVURLAsset(url: destination)
        let srcTracks = try await mediaTracks(of: src)
        let dstTracks = try await mediaTracks(of: dst)

        guard srcTracks.count == dstTracks.count else {
            return VerifyReport(ok: false, details: [tr("Track count mismatch: source \(srcTracks.count) / output \(dstTracks.count)", "트랙 수 불일치: 원본 \(srcTracks.count) / 결과 \(dstTracks.count)")])
        }

        var details: [String] = []
        var ok = true
        let steps = Double(max(srcTracks.count * 2, 1))
        var step = 0.0
        var startOffsets: [(src: CMTime, dst: CMTime, type: AVMediaType)] = []

        for (index, pair) in zip(srcTracks, dstTracks).enumerated() {
            let kind = pair.0.mediaType == .video ? tr("Video", "영상") : tr("Audio", "오디오")
            let name = tr("\(kind) track \(index + 1)", "\(kind) 트랙 \(index + 1)")
            let base = step
            let a = try await digest(of: pair.0, in: src) { progress((base + $0) / steps) }
            step += 1
            let base2 = step
            let b = try await digest(of: pair.1, in: dst) { progress((base2 + $0) / steps) }
            step += 1

            var problems: [String] = []
            var notes: [String] = []
            if a.count != b.count { problems.append(tr("sample count \(a.count)/\(b.count)", "샘플 수 \(a.count)/\(b.count)")) }
            if a.codec != b.codec { problems.append(tr("codec \(a.codec)/\(b.codec)", "코덱 \(a.codec)/\(b.codec)")) }
            if a.hash != b.hash { problems.append(tr("compressed data differs", "압축 데이터 불일치")) }
            let timing = compareTiming(a.timing, b.timing, presentedEnd: presentedEnd(a.timing, a.segments))
            if let problem = timing.problem { problems.append(problem) }
            notes.append(contentsOf: timing.notes)
            if let edits = compareSegments(a.segments, b.segments) { problems.append(edits) }

            if problems.isEmpty {
                details.append(tr("\(name): \(a.count) samples · data, timestamps and edit list all match (\(a.codec))", "\(name): \(a.count)개 샘플 · 데이터·타임스탬프·편집 구간 모두 일치 (\(a.codec))"))
                notes.forEach { details.append("  ↳ " + tr("Note: \($0)", "참고: \($0)")) }
            } else {
                ok = false
                details.append("\(name): " + tr("mismatch", "불일치") + " — " + problems.joined(separator: ", "))
            }
            if let s = presentedStart(a.timing, a.segments), let d = presentedStart(b.timing, b.segments) {
                startOffsets.append((s, d, pair.0.mediaType))
            }
        }

        if let video = startOffsets.first(where: { $0.type == .video }),
           let audio = startOffsets.first(where: { $0.type == .audio }) {
            let before = CMTimeSubtract(audio.src, video.src)
            let after = CMTimeSubtract(audio.dst, video.dst)
            let same = CMTimeCompare(before, after) == 0
            if !same { ok = false }
            details.append(String(
                format: tr("A/V playback start offset: %+.4f ms → %+.4f ms (%@)", "A/V 재생 시작 오프셋: %+.4fms → %+.4fms (%@)"),
                before.seconds * 1000, after.seconds * 1000, same ? tr("same", "동일") : tr("shifted", "어긋남")
            ))
        }
        progress(1)
        return VerifyReport(ok: ok, details: details)
    }

    private static func mediaTracks(of asset: AVURLAsset) async throws -> [AVAssetTrack] {
        try await asset.load(.tracks).filter { $0.mediaType == .video || $0.mediaType == .audio }
    }

    // MARK: - Timing

    struct PacketTiming: Equatable {
        var pts: CMTime
        var dts: CMTime
        var duration: CMTime
    }

    struct Segment {
        var source: CMTimeRange
        var target: CMTimeRange
        var isEmpty: Bool
    }

    private struct Digest {
        var count: Int
        var hash: String
        var codec: String
        var timing: [PacketTiming]
        var segments: [Segment]
    }

    /// Where on the movie timeline the track's first sample is actually presented: its first PTS
    /// mapped through the edit list. Using this (rather than the raw PTS) means a shift written as
    /// an edit-list offset is treated the same as one written into the timestamps.
    private static func presentedStart(_ timing: [PacketTiming], _ segments: [Segment]) -> CMTime? {
        guard let first = timing.map(\.pts).min() else { return nil }
        guard let segment = segments.first(where: { !$0.isEmpty }) else { return first }
        let into = CMTimeMaximum(CMTimeSubtract(first, segment.source.start), .zero)
        return CMTimeAdd(segment.target.start, into)
    }

    /// End of what is actually presented for the track: the last edit-list segment's target end,
    /// or the last packet's end when there is no edit list.
    private static func presentedEnd(_ timing: [PacketTiming], _ segments: [Segment]) -> CMTime? {
        if let last = segments.last(where: { !$0.isEmpty }) { return last.target.end }
        return timing.compactMap { $0.duration.isValid ? CMTimeAdd($0.pts, $0.duration) : nil }.max { CMTimeCompare($0, $1) < 0 }
    }

    /// Any PTS/DTS difference, or a duration difference inside the presented range, is a failure.
    /// The one tolerated case is the final packet's duration changing while both versions still
    /// reach the presented end: AVFoundation clips that packet to the edit-list end, which only
    /// removes time that is never shown or heard.
    private static func compareTiming(
        _ a: [PacketTiming], _ b: [PacketTiming], presentedEnd: CMTime?
    ) -> (problem: String?, notes: [String]) {
        guard a.count == b.count else { return (tr("timing entry count \(a.count)/\(b.count)", "타이밍 항목 수 \(a.count)/\(b.count)"), []) }
        var notes: [String] = []
        for (i, (x, y)) in zip(a, b).enumerated() {
            if CMTimeCompare(x.pts, y.pts) != 0 {
                let delta = CMTimeSubtract(y.pts, x.pts).seconds * 1000
                return (String(format: tr("packet %d PTS is off by %+.4f ms", "%d번째 패킷 PTS가 %+.4fms 어긋남"), i, delta), [])
            }
            if x.dts.isValid, y.dts.isValid, CMTimeCompare(x.dts, y.dts) != 0 {
                let delta = CMTimeSubtract(y.dts, x.dts).seconds * 1000
                return (String(format: tr("packet %d DTS is off by %+.4f ms", "%d번째 패킷 DTS가 %+.4fms 어긋남"), i, delta), [])
            }
            if x.duration.isValid, y.duration.isValid, CMTimeCompare(x.duration, y.duration) != 0 {
                // Only tolerated when BOTH versions of the final packet already end at/after the
                // presented end, i.e. the whole difference lies in time that is never shown or heard.
                let xEnd = CMTimeAdd(x.pts, x.duration)
                let yEnd = CMTimeAdd(y.pts, y.duration)
                if i == a.count - 1, let end = presentedEnd,
                   CMTimeCompare(xEnd, end) >= 0, CMTimeCompare(yEnd, end) >= 0 {
                    let delta = CMTimeSubtract(y.duration, x.duration).seconds * 1000
                    notes.append(String(
                        format: tr("last packet duration is %.3f ms %@ (only after the playback end; playback is unaffected)", "마지막 패킷 길이가 %.3fms %@ (재생 끝 이후 구간만 달라짐, 재생 구간 영향 없음)"),
                        abs(delta), delta < 0 ? tr("shorter", "짧아짐") : tr("longer", "길어짐")
                    ))
                } else {
                    return (tr("packet \(i) duration differs", "\(i)번째 패킷 길이 불일치"), [])
                }
            }
        }
        return (nil, notes)
    }

    private static func compareSegments(_ a: [Segment], _ b: [Segment]) -> String? {
        guard a.count == b.count else { return tr("edit segment count \(a.count)/\(b.count)", "편집 구간 수 \(a.count)/\(b.count)") }
        for (i, (x, y)) in zip(a, b).enumerated() {
            let same = x.isEmpty == y.isEmpty
                && CMTimeCompare(x.target.start, y.target.start) == 0
                && CMTimeCompare(x.target.duration, y.target.duration) == 0
                && (x.isEmpty || (CMTimeCompare(x.source.start, y.source.start) == 0
                    && CMTimeCompare(x.source.duration, y.source.duration) == 0))
            if !same { return tr("edit-list segment \(i) differs", "\(i)번째 편집 구간(edit list) 불일치") }
        }
        return nil
    }

    // MARK: - Digest

    private static func digest(
        of track: AVAssetTrack,
        in asset: AVURLAsset,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Digest {
        let total = try await asset.load(.duration).seconds
        let codec = try await track.load(.formatDescriptions).first
            .map { fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
        let segments = try await track.load(.segments).map {
            Segment(source: $0.timeMapping.source, target: $0.timeMapping.target, isEmpty: $0.isEmpty)
        }

        return try await Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read for verification.", "검증용 읽기에 실패했습니다.")) }

            // The writer may regroup packets into different buffers (e.g. AAC), so compare per packet:
            // one hasher for the payload bytes, one for the packet-size sequence.
            var hasher = SHA256()
            var sizeHasher = SHA256()
            var count = 0
            var timing: [PacketTiming] = []
            let throttle = ProgressThrottle(total: total, report: progress)
            while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
                let packets = CMSampleBufferGetNumSamples(sample)
                count += packets
                throttle.update(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                timing.append(contentsOf: packetTimings(of: sample, packets: packets))
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let length = CMBlockBufferGetDataLength(block)

                var sizes = [Int](repeating: 0, count: packets)
                var needed = 0
                if CMSampleBufferGetSampleSizeArray(sample, entryCount: packets, arrayToFill: &sizes, entriesNeededOut: &needed) != noErr
                    || needed != packets {
                    sizes = [Int](repeating: packets > 0 ? length / packets : length, count: max(packets, 1))
                }
                for size in sizes {
                    var size64 = UInt64(size)
                    withUnsafeBytes(of: &size64) { sizeHasher.update(bufferPointer: $0) }
                }
                guard length > 0 else { continue }
                var data = Data(count: length)
                let status = data.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
                }
                guard status == kCMBlockBufferNoErr else { throw CoreError(tr("Couldn't read sample data.", "샘플 데이터를 읽지 못했습니다.")) }
                hasher.update(data: data)
            }
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            if reader.status == .failed { throw reader.error ?? CoreError(tr("Couldn't read for verification.", "검증용 읽기에 실패했습니다.")) }

            let hex = (Array(hasher.finalize()) + Array(sizeHasher.finalize()))
                .map { String(format: "%02x", $0) }.joined()
            return Digest(count: count, hash: hex, codec: codec, timing: timing, segments: segments)
        }.value
    }

    /// Expands one sample buffer into per-packet timings, independent of how the packets are grouped.
    /// Video buffers carry one timing entry per frame; audio buffers may carry a single entry that
    /// covers a run of packets, in which case packet i starts at pts + i * (duration / packets).
    static func packetTimings(of sample: CMSampleBuffer, packets: Int) -> [PacketTiming] {
        // Marker buffers (no samples, e.g. "previous sample ends here") carry no media timing.
        guard packets > 0 else { return [] }
        var needed = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &needed)
        var entries = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid),
            count: max(needed, 1)
        )
        guard needed > 0,
              CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: needed, arrayToFill: &entries, entriesNeededOut: &needed) == noErr
        else {
            return [PacketTiming(
                pts: CMSampleBufferGetPresentationTimeStamp(sample),
                dts: CMSampleBufferGetDecodeTimeStamp(sample),
                duration: CMSampleBufferGetDuration(sample)
            )]
        }
        if needed == packets {
            return entries.prefix(needed).map {
                PacketTiming(pts: $0.presentationTimeStamp, dts: $0.decodeTimeStamp, duration: $0.duration)
            }
        }
        // One entry shared by several packets: every packet has the entry's duration.
        let entry = entries[0]
        return (0..<packets).map { i in
            let offset = CMTimeMultiply(entry.duration, multiplier: Int32(i))
            return PacketTiming(
                pts: CMTimeAdd(entry.presentationTimeStamp, offset),
                dts: entry.decodeTimeStamp.isValid ? CMTimeAdd(entry.decodeTimeStamp, offset) : .invalid,
                duration: entry.duration
            )
        }
    }
}
