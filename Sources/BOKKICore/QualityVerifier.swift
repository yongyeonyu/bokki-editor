import AVFoundation

/// Measures how close a re-encoded range is to its source: luma SSIM (the gate) and luma PSNR (reported) on the stored
/// bit depth, sampled. Re-encoded video can never be bit-identical, so this is the lossless check's counterpart: frame
/// count and display times are still verified exactly elsewhere; this adds a numeric picture-quality floor.
public enum QualityVerifier {
    public struct Stats: Sendable, Equatable {
        public var frames: Int
        public var averagePSNR: Double
        public var minimumPSNR: Double
        /// Structural similarity of the luma (0 ... 1, 1 = identical), averaged over 8×8 windows of the sampled grid: the
        /// usual SSIM, which tracks what the eye notices better than PSNR. NaN when the pictures could not be compared.
        public var averageSSIM: Double = .nan
        public var minimumSSIM: Double = .nan
        /// True when only a spread of the frames was compared (a long sped-up cut).
        public var sampled = false
    }

    /// The quality floor: average SSIM over the compared frames, and no single frame below `minimumSSIMFloor`.
    // Measured with this very function on real iPhone 4K60 HLG footage (65 Mbit/s), re-encoded by the export at a multiple of
    // the source bitrate: 2× → 0.996 average / 0.992 worst frame (ffmpeg's ssim filter says 0.995 for the same file);
    // 0.3× (39 Mbit/s) → 0.990 / 0.960, still fine; 0.1× (13 Mbit/s, PSNR 41.7 dB) → 0.984 / 0.913, visibly soft, refused by
    // the worst frame; 0.03× → 0.959 / 0.866. The floors sit between the last two, where the former PSNR gate (42 dB) also drew the line.
    public static let averageSSIMFloor = 0.97
    public static let minimumSSIMFloor = 0.94
    /// The former PSNR floor (average dB, worst frame), used only when SSIM is not available.
    public static let averageFloor = 42.0
    public static let minimumFloor = 38.0

    public static func passes(_ stats: Stats) -> Bool {
        if stats.averageSSIM.isNaN { return stats.averagePSNR >= averageFloor && stats.minimumPSNR >= minimumFloor }
        return stats.averageSSIM >= averageSSIMFloor && stats.minimumSSIM >= minimumSSIMFloor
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
        // The reader hands out media times; the grid's times (and the ranges) are movie times. A camera file whose edit list
        // trims the first frames shifts one against the other, so a delivered time is mapped through the edit list before it
        // is compared with a grid time (the same mapping FrameGrid applies).
        let edits = try await sv.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping)
        func movieTime(_ pts: CMTime) -> CMTime {
            guard let edit = edits.first(where: { $0.source.containsTime(pts) }) else { return pts }
            return CMTimeAdd(edit.target.start, CMTimeSubtract(pts, edit.source.start))
        }
        return try await Task.detached(priority: .utility) {
            let peak = tenBit ? 1023.0 : 255.0
            var sum = 0.0, minimum = Double.infinity, count = 0
            var ssimSum = 0.0, ssimMinimum = Double.infinity
            func add(_ m: (psnr: Double, ssim: Double)) {
                sum += m.psnr; minimum = min(minimum, m.psnr); ssimSum += m.ssim; ssimMinimum = min(ssimMinimum, m.ssim); count += 1
            }
            func result() -> Stats {
                Stats(frames: count, averagePSNR: sum / Double(count), minimumPSNR: minimum, averageSSIM: ssimSum / Double(count), minimumSSIM: ssimMinimum)
            }
            let half = 0.5 / max(nominalRate, 1)
            // sampling only pays when the full comparison would decode a lot: more source frames than ten seconds of 60 fps
            if speed > 1, let sourceTimes, sourceTimes.count > 600 {
                // the output frames the render kept, in order; a spread of them is compared
                var kept: [Int] = []
                while case let i = Renderer.keptIndex(kept.count, speed: speed), i < sourceTimes.count { kept.append(i) }
                guard !kept.isEmpty else { throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.") + " [kept 0 of \(sourceTimes.count)]") }
                let n = min(max(maxSamples, 1), kept.count)
                let chosen = (0..<n).map { kept.count == n ? $0 : Int((Double($0) * Double(kept.count - 1) / Double(max(n - 1, 1))).rounded()) }
                let b = try Frames(asset: output, track: ov, range: outputRange, tenBit: tenBit)
                var j = 0, y = b.next()
                for output in chosen {
                    while j < output, y != nil { y = b.next(); j += 1 }
                    guard let out = y else { throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.") + " [output has \(j) frames, wanted #\(output) of \(kept.count)]") }
                    // the source frame from its own keyframe: the reader decodes from the sync sample before the time and hands out
                    // the frame shown AT the range start first (a frame that spans the start is delivered with its time clipped to
                    // it), so the range starts exactly on the grid time. The grid is read from the same sample table, so the two
                    // agree; a frame that still lands more than half a frame away is a mismatch, not a comparison.
                    let t = sourceTimes[kept[output]]
                    let a = try Frames(asset: source, track: sv, range: CMTimeRange(start: t, duration: CMTime(value: 1, timescale: 4)), tenBit: tenBit)
                    guard let x = a.next(), abs(CMTimeSubtract(movieTime(x.time), t).seconds) <= half else {
                        throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.") + String(format: " [source frame #%d at %.4f s not found]", kept[output], t.seconds))
                    }
                    let m = Self.lumaMetrics(x.picture, out.picture, peak: peak, tenBit: tenBit, stride: max(stride, 1))
                    debugLog(String(format: "sample out #%d vs src #%d at %.4f (media %.4f): psnr %.1f ssim %.4f", output, kept[output], t.seconds, x.time.seconds, m.psnr, m.ssim))
                    add(m)
                }
                var stats = result(); stats.sampled = count < kept.count
                return stats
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
                    add(Self.lumaMetrics(frame.picture, y.picture, peak: peak, tenBit: tenBit, stride: max(stride, 1)))
                }
                if b.next() != nil || count == 0 {
                    throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다."))
                }
            } else {
                // Pair the pictures by their display time, not by their count: the two ranges can start or end a fraction of a
                // frame apart, which adds or drops one picture at the edge without changing any picture. Each source picture
                // takes the output picture shown at the same time (within half a frame); the display times are verified elsewhere.
                var pending = b.next()
                var x = a.next()
                while let frame = x {
                    defer { x = a.next() }
                    let at = CMTimeSubtract(frame.time, sourceRange.start).seconds
                    while let p = pending, CMTimeSubtract(p.time, outputRange.start).seconds < at - half { pending = b.next() }
                    guard let p = pending, abs(CMTimeSubtract(p.time, outputRange.start).seconds - at) <= half else { continue }
                    add(Self.lumaMetrics(frame.picture, p.picture, peak: peak, tenBit: tenBit, stride: max(stride, 1)))
                    pending = b.next()
                }
                if count == 0 {
                    throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다."))
                }
            }
            return result()
        }.value
    }

    /// Luma PSNR and SSIM of one picture pair on the sampled grid (every `stride`-th pixel in both directions). SSIM is the
    /// mean over 8×8 windows of that grid (the common block form, as ffmpeg's `ssim` filter computes it) with the usual
    /// constants C1 = (0.01 L)², C2 = (0.03 L)².
    private static func lumaMetrics(_ a: CVPixelBuffer, _ b: CVPixelBuffer, peak: Double, tenBit: Bool, stride: Int) -> (psnr: Double, ssim: Double) {
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = min(CVPixelBufferGetWidthOfPlane(a, 0), CVPixelBufferGetWidthOfPlane(b, 0))
        let h = min(CVPixelBufferGetHeightOfPlane(a, 0), CVPixelBufferGetHeightOfPlane(b, 0))
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0), let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0) else { return (0, 0) }
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0), rb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        // the sampled grid as two rows of values at a time is enough for PSNR; SSIM needs 8-row windows, so the grid is
        // gathered first (a 4K frame at stride 2 is 2 M values per side)
        let gw = (w + stride - 1) / stride, gh = (h + stride - 1) / stride
        var ga = [Float](repeating: 0, count: gw * gh), gb = ga
        for (gy, y) in Swift.stride(from: 0, to: h, by: stride).enumerated() {
            if tenBit {
                let la = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt16.self), lb = pb.advanced(by: y * rb).assumingMemoryBound(to: UInt16.self)
                for (gx, x) in Swift.stride(from: 0, to: w, by: stride).enumerated() { ga[gy * gw + gx] = Float(la[x] >> 6); gb[gy * gw + gx] = Float(lb[x] >> 6) }   // 10-bit samples sit in the high bits
            } else {
                let la = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt8.self), lb = pb.advanced(by: y * rb).assumingMemoryBound(to: UInt8.self)
                for (gx, x) in Swift.stride(from: 0, to: w, by: stride).enumerated() { ga[gy * gw + gx] = Float(la[x]); gb[gy * gw + gx] = Float(lb[x]) }
            }
        }
        var se = 0.0
        for i in 0..<(gw * gh) { let d = Double(ga[i] - gb[i]); se += d * d }
        let mse = se / Double(max(gw * gh, 1))
        let psnr = mse == 0 ? 99.0 : min(99.0, 10 * log10(peak * peak / mse))

        let c1 = (0.01 * peak) * (0.01 * peak), c2 = (0.03 * peak) * (0.03 * peak)
        var ssimSum = 0.0, windows = 0
        let block = 8
        var by = 0
        while by + block <= gh {
            var bx = 0
            while bx + block <= gw {
                var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
                for y in by..<(by + block) {
                    let row = y * gw
                    for x in bx..<(bx + block) {
                        let va = Double(ga[row + x]), vb = Double(gb[row + x])
                        sa += va; sb += vb; saa += va * va; sbb += vb * vb; sab += va * vb
                    }
                }
                let n = Double(block * block)
                let ma = sa / n, mb = sb / n
                let va = saa / n - ma * ma, vb = sbb / n - mb * mb, cov = sab / n - ma * mb
                ssimSum += ((2 * ma * mb + c1) * (2 * cov + c2)) / ((ma * ma + mb * mb + c1) * (va + vb + c2))
                windows += 1
                bx += block
            }
            by += block
        }
        return (psnr, windows > 0 ? ssimSum / Double(windows) : (mse == 0 ? 1 : 0))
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
