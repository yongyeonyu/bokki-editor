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

    /// The luma of one picture on a sampled grid (every `stride`-th pixel in both directions), as the comparison sees it.
    public struct LumaGrid: Sendable {
        public var width: Int, height: Int, tenBit: Bool
        public var values: [UInt16]
    }

    /// A kept source frame of a sped-up render, taken while the render decoded it (so the quality check never has to find it in
    /// the source again): the output frame with this index is compared against this grid.
    public struct Reference: Sendable {
        public var index: Int
        public var grid: LumaGrid
    }

    /// Up to `maxSamples` output frames spread evenly over `count` (the first and the last always included).
    public static func sampleIndices(count: Int, maxSamples: Int = 48) -> [Int] {
        guard count > 0 else { return [] }
        let n = min(max(maxSamples, 1), count)
        if n == count { return Array(0..<count) }
        return (0..<n).map { Int((Double($0) * Double(count - 1) / Double(n - 1)).rounded()) }
    }

    /// A grid coarse enough to keep a reference small: 4K frames every 4th pixel (about 1 MB each), smaller ones every 2nd.
    public static func gridStride(width: Int) -> Int { width > 2000 ? 4 : 2 }

    /// What the reference frames of one export may hold at most, together: they stay in memory from the render of each sped-up
    /// cut until the verification after the whole export. At 48 grids of about 1 MB per 4K cut, a film with twenty sped-up 4K
    /// cuts held about 1 GB (an iPhone app is stopped well before that).
    public static let referenceBudgetBytes = 64 << 20

    /// How many reference grids each of `cuts` sped-up cuts keeps, and how coarse they are, so that all of them fit in `budget`:
    /// fewer samples first (down to 16 a cut), then a coarser grid (up to every 16th pixel), then fewer samples again (at least 4).
    public static func referencePlan(cuts: Int, width: Int, height: Int, budget: Int = referenceBudgetBytes) -> (samples: Int, stride: Int) {
        var stride = gridStride(width: width)
        guard cuts > 0, width > 0, height > 0 else { return (48, stride) }
        func bytes(_ s: Int) -> Int { ((width + s - 1) / s) * ((height + s - 1) / s) * MemoryLayout<UInt16>.size }
        func fit(_ s: Int) -> Int { budget / max(cuts * bytes(s), 1) }
        if fit(stride) >= 48 { return (48, stride) }
        if fit(stride) >= 16 { return (fit(stride), stride) }
        while stride < 16, fit(stride) < 16 { stride *= 2 }
        return (min(max(fit(stride), 4), 48), stride)
    }

    /// Comparisons that decode every source frame again are affordable up to this many source frames; past it a sped-up cut
    /// is compared on references captured during its render.
    public static let fullCompareLimit = 600

    /// Compares `sourceRange` of the source with `outputRange` of the output, frame by frame in display order.
    /// `speed` > 1 compares only the source frames a sped-up render keeps.
    /// `stride` samples every n-th pixel in both directions to keep 4K affordable.
    public static func psnr(
        source: AVAsset, sourceRange: CMTimeRange,
        output: AVAsset, outputRange: CMTimeRange,
        stride: Int = 2,
        speed: Double = 1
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
            var sum = 0.0, minimum = Double.infinity, count = 0
            var ssimSum = 0.0, ssimMinimum = Double.infinity
            func add(_ m: (psnr: Double, ssim: Double)) {
                sum += m.psnr; minimum = min(minimum, m.psnr); ssimSum += m.ssim; ssimMinimum = min(ssimMinimum, m.ssim); count += 1
            }
            let stride = max(stride, 1)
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
                    add(metrics(lumaGrid(frame.picture, stride: stride), lumaGrid(y.picture, stride: stride)))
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
                    add(metrics(lumaGrid(frame.picture, stride: stride), lumaGrid(p.picture, stride: stride)))
                    pending = b.next()
                }
                if count == 0 {
                    throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다."))
                }
            }
            return Stats(frames: count, averagePSNR: sum / Double(count), minimumPSNR: minimum, averageSSIM: ssimSum / Double(count), minimumSSIM: ssimMinimum)
        }.value
    }

    /// What decoding a stretch of the output gave, against decoding the same stretch of the source.
    public struct DecodeMatch: Sendable {
        public var expected: Int      // source frames in the stretch
        public var matched: Int       // output frames shown at the same times
        public var minimumPSNR: Double
        /// Every source picture came out of the output at its time and looks the same (a stream copy decodes to the very same
        /// pictures, so anything under 50 dB means a picture was decoded from the wrong or a missing reference frame).
        public var ok: Bool { expected > 0 && matched == expected && minimumPSNR >= 50 }
    }

    /// Decodes `sourceRange` of the source and `outputRange` of the output and pairs their pictures by display time. Used across
    /// the joins of stream copies: the bytes of every frame can be right while a B-frame next to a join still decodes wrong,
    /// because a frame it refers to was left out (or another one put in its place).
    public static func decodeMatch(source: AVAsset, sourceRange: CMTimeRange, output: AVAsset, outputRange: CMTimeRange, stride: Int = 4) async throws -> DecodeMatch {
        guard let sv = try await source.loadTracks(withMediaType: .video).first,
              let ov = try await output.loadTracks(withMediaType: .video).first else {
            throw CoreError(tr("No video track to compare.", "비교할 영상 트랙이 없습니다."))
        }
        let rate = Double(try await sv.load(.nominalFrameRate))
        return try await CutVerifier.readChecked {
            let half = 0.5 / max(rate, 1)
            let a = try Frames(asset: source, track: sv, range: sourceRange, tenBit: false)
            let b = try Frames(asset: output, track: ov, range: outputRange, tenBit: false)
            var expected = 0, matched = 0, minimum = 99.0
            var pending = b.next()
            while let frame = a.next() {
                try Task.checkCancellation()
                let at = CMTimeSubtract(frame.time, sourceRange.start).seconds
                // the reader can hand out a picture that starts just before the range: it is not part of the stretch
                guard at > -half, CMTimeCompare(frame.time, sourceRange.end) < 0 else { continue }
                expected += 1
                while let p = pending, CMTimeSubtract(p.time, outputRange.start).seconds < at - half { pending = b.next() }
                guard let p = pending, abs(CMTimeSubtract(p.time, outputRange.start).seconds - at) <= half else { continue }
                matched += 1
                minimum = min(minimum, joinPSNR(frame.picture, p.picture, stride: stride))
                pending = b.next()
            }
            return DecodeMatch(expected: expected, matched: matched, minimumPSNR: matched > 0 ? minimum : 0)
        }
    }

    /// Copy joins only use PSNR. Compare the same sampled luma values directly,
    /// skipping arithmetic on identical rows. Keep full SSIM for rendered frames.
    static func joinPSNR(_ a: CVPixelBuffer, _ b: CVPixelBuffer, stride: Int) -> Double {
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        guard CVPixelBufferGetPixelFormatType(a) == format, CVPixelBufferGetPixelFormatType(b) == format else {
            return metrics(lumaGrid(a, stride: stride), lumaGrid(b, stride: stride)).psnr
        }
        let w = min(CVPixelBufferGetWidthOfPlane(a, 0), CVPixelBufferGetWidthOfPlane(b, 0))
        let h = min(CVPixelBufferGetHeightOfPlane(a, 0), CVPixelBufferGetHeightOfPlane(b, 0))
        guard w > 0, h > 0, stride > 0, CVPixelBufferLockBaseAddress(a, .readOnly) == kCVReturnSuccess else { return 0 }
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return 0 }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0),
              let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0) else { return 0 }
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0), rb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        var sum = 0.0
        for y in Swift.stride(from: 0, to: h, by: stride) {
            let lhs = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt8.self)
            let rhs = pb.advanced(by: y * rb).assumingMemoryBound(to: UInt8.self)
            if memcmp(lhs, rhs, w) == 0 { continue }
            for x in Swift.stride(from: 0, to: w, by: stride) {
                let d = Double(lhs[x]) - Double(rhs[x])
                sum += d * d
            }
        }
        let count = ((w - 1) / stride + 1) * ((h - 1) / stride + 1)
        return sum == 0 ? 99 : min(99, 10 * log10(65025 / (sum / Double(count))))
    }

    /// Compares the output frames named by `references` (read in order from `outputRange`) with the source grids captured
    /// for them. Nothing of the source is decoded again, and no clock has to be matched: the output frame with index i is
    /// the i-th frame the render wrote.
    public static func compare(references: [Reference], output: AVAsset, outputRange: CMTimeRange) async throws -> Stats {
        try await compare(references: references, outputs: [(output, outputRange)])
    }

    /// The same over several files that hold the output's frames one after another (a cut rendered in pieces).
    public static func compare(references: [Reference], outputs: [(asset: AVAsset, range: CMTimeRange)]) async throws -> Stats {
        var tracks: [(AVAsset, AVAssetTrack, CMTimeRange)] = []
        for piece in outputs {
            guard let ov = try await piece.asset.loadTracks(withMediaType: .video).first else { throw CoreError(tr("No video track to compare.", "비교할 영상 트랙이 없습니다.")) }
            tracks.append((piece.asset, ov, piece.range))
        }
        guard let first = references.first else { throw CoreError(tr("No reference frames to compare.", "비교할 기준 프레임이 없습니다.")) }
        let tenBit = first.grid.tenBit
        let wanted = references.sorted { $0.index < $1.index }
        return try await Task.detached(priority: .utility) {
            // the output frames in order across the files
            var readers = [Frames?](repeating: nil, count: tracks.count)
            var at = 0
            func next() throws -> (time: CMTime, picture: CVPixelBuffer)? {
                while at < tracks.count {
                    if readers[at] == nil { readers[at] = try Frames(asset: tracks[at].0, track: tracks[at].1, range: tracks[at].2, tenBit: tenBit) }
                    if let frame = readers[at]!.next() { return frame }
                    readers[at] = nil; at += 1
                }
                return nil
            }
            var sum = 0.0, minimum = Double.infinity, ssimSum = 0.0, ssimMinimum = Double.infinity, count = 0
            var j = 0, y = try next()
            for reference in wanted {
                while j < reference.index, y != nil { y = try next(); j += 1 }
                guard let out = y else {
                    throw CoreError(tr("The two videos have a different number of frames to compare.", "비교할 두 영상의 프레임 수가 다릅니다.") + " [output has \(j) frames, wanted #\(reference.index)]")
                }
                // the stride the reference was taken with: the one that gives its width (a coarse grid need not divide the width)
                let w = CVPixelBufferGetWidthOfPlane(out.picture, 0)
                let stride = reference.grid.width > 0
                    ? (1...32).first { (w + $0 - 1) / $0 == reference.grid.width } ?? max(w / reference.grid.width, 1) : 2
                let m = metrics(reference.grid, lumaGrid(out.picture, stride: stride))
                sum += m.psnr; minimum = min(minimum, m.psnr); ssimSum += m.ssim; ssimMinimum = min(ssimMinimum, m.ssim); count += 1
            }
            var stats = Stats(frames: count, averagePSNR: sum / Double(count), minimumPSNR: minimum, averageSSIM: ssimSum / Double(count), minimumSSIM: ssimMinimum)
            stats.sampled = true
            return stats
        }.value
    }

    /// Bi-planar formats whose luma is 10 bits in the high bits of 16-bit words (4:2:0, and the 4:2:2 / 4:4:4 a ProRes render uses).
    static let sixteenBitLuma: Set<OSType> = [
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
        kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
        kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange,
    ]

    /// The luma of a decoded picture on the sampled grid. The bit depth comes from the buffer itself (10-bit samples sit in
    /// the high bits of 16-bit words).
    public static func lumaGrid(_ a: CVPixelBuffer, stride: Int) -> LumaGrid {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        let format = CVPixelBufferGetPixelFormatType(a)
        let tenBit = sixteenBitLuma.contains(format)
        let w = CVPixelBufferGetWidthOfPlane(a, 0), h = CVPixelBufferGetHeightOfPlane(a, 0)
        let gw = (w + stride - 1) / stride, gh = (h + stride - 1) / stride
        var values = [UInt16](repeating: 0, count: gw * gh)
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0) else { return LumaGrid(width: gw, height: gh, tenBit: tenBit, values: values) }
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        for (gy, y) in Swift.stride(from: 0, to: h, by: stride).enumerated() {
            if tenBit {
                let la = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt16.self)
                for (gx, x) in Swift.stride(from: 0, to: w, by: stride).enumerated() { values[gy * gw + gx] = la[x] >> 6 }
            } else {
                let la = pa.advanced(by: y * ra).assumingMemoryBound(to: UInt8.self)
                for (gx, x) in Swift.stride(from: 0, to: w, by: stride).enumerated() { values[gy * gw + gx] = UInt16(la[x]) }
            }
        }
        return LumaGrid(width: gw, height: gh, tenBit: tenBit, values: values)
    }

    /// Luma PSNR and SSIM of two grids. SSIM is the mean over 8×8 windows of the grid (the common block form, as ffmpeg's
    /// `ssim` filter computes it) with the usual constants C1 = (0.01 L)², C2 = (0.03 L)².
    static func metrics(_ a: LumaGrid, _ b: LumaGrid) -> (psnr: Double, ssim: Double) {
        let peak = a.tenBit ? 1023.0 : 255.0
        let gw = min(a.width, b.width), gh = min(a.height, b.height)
        guard gw > 0, gh > 0 else { return (0, 0) }
        var se = 0.0
        for y in 0..<gh { for x in 0..<gw { let d = Double(a.values[y * a.width + x]) - Double(b.values[y * b.width + x]); se += d * d } }
        let mse = se / Double(gw * gh)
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
                    for x in bx..<(bx + block) {
                        let va = Double(a.values[y * a.width + x]), vb = Double(b.values[y * b.width + x])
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
            output.alwaysCopiesSampleData = false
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
