import AVFoundation

/// Measures how close a re-encoded range is to its source (luma PSNR on the stored bit depth, sampled).
/// Re-encoded video can never be bit-identical, so this is the lossless check's counterpart: frame count and
/// display times are still verified exactly elsewhere; this adds a numeric picture-quality floor.
public enum QualityVerifier {
    public struct Stats: Sendable, Equatable {
        public var frames: Int
        public var averagePSNR: Double
        public var minimumPSNR: Double
        /// True when only a spread of the frames was compared (a long sped-up cut).
        public var sampled = false
    }

    /// Default floor: average PSNR in dB, and no single frame below `minimumFloor`.
    // Measured on real iPhone 4K60 footage: a re-encode at 4.5x the source bitrate still lands near 44 dB average / 42 dB worst
    // frame, which is visually transparent. 42 / 38 keeps the gate meaningful without rejecting good results.
    public static let averageFloor = 42.0
    public static let minimumFloor = 38.0

    public static func passes(_ stats: Stats) -> Bool {
        stats.averagePSNR >= averageFloor && stats.minimumPSNR >= minimumFloor
    }

    /// Compares `sourceRange` of the source with `outputRange` of the output, frame by frame in display order.
    /// `speed` > 1 compares only the source frames a sped-up render keeps.
    /// `stride` samples every n-th pixel in both directions to keep 4K affordable.
    /// `sourceTimes` (the display times of the source frames in `sourceRange`, in order) switches a sped-up comparison to
    /// sampling: up to `maxSamples` kept frames spread over the cut, each decoded from its own keyframe. Without it every
    /// source frame is decoded again — for a 16× cut that is sixteen decoded frames per compared frame.
    public static func psnr(
        source: AVAsset, sourceRange: CMTimeRange,
        output: AVAsset, outputRange: CMTimeRange,
        stride: Int = 2,
        speed: Double = 1,
        sourceTimes: [CMTime]? = nil,
        maxSamples: Int = 48
    ) async throws -> Stats {
        guard let sv = try await source.loadTracks(withMediaType: .video).first,
              let ov = try await output.loadTracks(withMediaType: .video).first,
              let format = try await sv.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to compare.", "비교할 영상 트랙이 없습니다."))
        }
        let bits = (CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int) ?? 8
        let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String ?? ""
        let tenBit = bits >= 10 || transfer.contains("HLG") || transfer.contains("2084")

        let nominalRate = Double(try await sv.load(.nominalFrameRate))
        return try await Task.detached(priority: .utility) {
            let peak = tenBit ? 1023.0 : 255.0
            var sum = 0.0, minimum = Double.infinity, count = 0
            // sampling only pays when the full comparison would decode a lot: more source frames than ten seconds of 60 fps
            if speed > 1, let sourceTimes, sourceTimes.count > 600 {
                // the output frames the render kept, in order; a spread of them is compared
                var kept: [Int] = []
                while case let i = Renderer.keptIndex(kept.count, speed: speed), i < sourceTimes.count { kept.append(i) }
                guard !kept.isEmpty else { throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.")) }
                let n = min(max(maxSamples, 1), kept.count)
                let chosen = (0..<n).map { kept.count == n ? $0 : Int((Double($0) * Double(kept.count - 1) / Double(max(n - 1, 1))).rounded()) }
                let b = try Frames(asset: output, track: ov, range: outputRange, tenBit: tenBit)
                var j = 0, y = b.next()
                for output in chosen {
                    while j < output, y != nil { y = b.next(); j += 1 }
                    guard let out = y else { throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.")) }
                    // the source frame from its own keyframe: the reader starts decoding at the sync sample before the time
                    let t = sourceTimes[kept[output]]
                    let a = try Frames(asset: source, track: sv, range: CMTimeRange(start: t, duration: CMTime(value: 1, timescale: 10)), tenBit: tenBit)
                    guard let x = a.next() else { throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.")) }
                    let value = Self.lumaPSNR(x.picture, out.picture, peak: peak, tenBit: tenBit, stride: max(stride, 1))
                    sum += value; minimum = min(minimum, value); count += 1
                }
                return Stats(frames: count, averagePSNR: sum / Double(count), minimumPSNR: minimum, sampled: count < kept.count)
            }
            let a = try Frames(asset: source, track: sv, range: sourceRange, tenBit: tenBit)
            let b = try Frames(asset: output, track: ov, range: outputRange, tenBit: tenBit)
            if speed != 1 {
                // a retimed render has its own frame times: compare in order (a sped-up one keeps only some frames)
                var index = 0, written = 0
                var x = a.next()
                while let frame = x {
                    defer { index += 1; x = a.next() }
                    if speed > 1 {
                        guard index == Renderer.keptIndex(written, speed: speed) else { continue }
                        written += 1
                    }
                    guard let y = b.next() else { throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.")) }
                    let value = Self.lumaPSNR(frame.picture, y.picture, peak: peak, tenBit: tenBit, stride: max(stride, 1))
                    sum += value; minimum = min(minimum, value); count += 1
                }
                if b.next() != nil || count == 0 {
                    throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다."))
                }
            } else {
                // Pair the pictures by their display time, not by their count: the two ranges can start or end a fraction of a
                // frame apart, which adds or drops one picture at the edge without changing any picture. Each source picture
                // takes the output picture shown at the same time (within half a frame); the display times are verified elsewhere.
                let half = 0.5 / max(nominalRate, 1)
                var pending = b.next()
                var x = a.next()
                while let frame = x {
                    defer { x = a.next() }
                    let at = CMTimeSubtract(frame.time, sourceRange.start).seconds
                    while let p = pending, CMTimeSubtract(p.time, outputRange.start).seconds < at - half { pending = b.next() }
                    guard let p = pending, abs(CMTimeSubtract(p.time, outputRange.start).seconds - at) <= half else { continue }
                    let value = Self.lumaPSNR(frame.picture, p.picture, peak: peak, tenBit: tenBit, stride: max(stride, 1))
                    sum += value; minimum = min(minimum, value); count += 1
                    pending = b.next()
                }
                if count == 0 {
                    throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다."))
                }
            }
            return Stats(frames: count, averagePSNR: sum / Double(count), minimumPSNR: minimum)
        }.value
    }

    private static func lumaPSNR(_ a: CVPixelBuffer, _ b: CVPixelBuffer, peak: Double, tenBit: Bool, stride: Int) -> Double {
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = min(CVPixelBufferGetWidthOfPlane(a, 0), CVPixelBufferGetWidthOfPlane(b, 0))
        let h = min(CVPixelBufferGetHeightOfPlane(a, 0), CVPixelBufferGetHeightOfPlane(b, 0))
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0), let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0) else { return 0 }
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0), rb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        var se = 0.0, n = 0.0
        for y in Swift.stride(from: 0, to: h, by: stride) {
            if tenBit {
                let la = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt16.self), lb = pb.advanced(by: y * rb).assumingMemoryBound(to: UInt16.self)
                for x in Swift.stride(from: 0, to: w, by: stride) {
                    let d = Double(Int(la[x] >> 6) - Int(lb[x] >> 6))   // 10-bit samples are stored in the high bits
                    se += d * d; n += 1
                }
            } else {
                let la = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt8.self), lb = pb.advanced(by: y * rb).assumingMemoryBound(to: UInt8.self)
                for x in Swift.stride(from: 0, to: w, by: stride) {
                    let d = Double(Int(la[x]) - Int(lb[x]))
                    se += d * d; n += 1
                }
            }
        }
        let mse = se / max(n, 1)
        return mse == 0 ? 99.0 : min(99.0, 10 * log10(peak * peak / mse))
    }

    /// Decoded frames of a range in display order. The reader returns decode order, so frames are re-sorted
    /// by presentation time in small windows (B-frame reorder depth is tiny).
    private final class Frames {
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private var window: [(CMTime, CVPixelBuffer)] = []
        private var ended = false

        init(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, tenBit: Bool) throws {
            reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let pixel = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixel])
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the video for the quality check.", "화질 확인을 위해 영상을 읽지 못했습니다.")) }
        }

        func next() -> (time: CMTime, picture: CVPixelBuffer)? {
            while window.count < 8, !ended {
                guard let sample = output.copyNextSampleBuffer() else { ended = true; break }
                guard CMSampleBufferGetNumSamples(sample) > 0, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                window.append((CMSampleBufferGetPresentationTimeStamp(sample), buffer))
            }
            guard !window.isEmpty else { return nil }
            let i = window.indices.min { CMTimeCompare(window[$0].0, window[$1].0) < 0 }!
            let (time, picture) = window.remove(at: i)
            return (time, picture)
        }
    }
}
