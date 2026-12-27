import AVFoundation

/// Reads the barcode of every frame and the tone bursts of the sound out of a movie made from
/// `VerifyVideoMaker` clips. Works on the movie timeline (edit lists applied), without any reference to a source file.
public enum ContentAnalyzer {
    public struct Frame { public var time: Double; public var clip: Int; public var index: Int }
    public struct Burst { public var time: Double; public var clip: Int; public var burst: Int; public var peak: Float }
    public struct Result { public var frames: [Frame]; public var bursts: [Burst]; public var duration: Double; public var undecodableFrames: Int }

    public static func analyze(_ url: URL) async throws -> Result {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        var frames: [Frame] = [], undecodable = 0
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let mapping = try await track.load(.segments)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? NSError(domain: "analyze", code: 1) }
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard CMSampleBufferGetNumSamples(sample) > 0, let image = CMSampleBufferGetImageBuffer(sample) else { continue }
                var t = CMSampleBufferGetPresentationTimeStamp(sample)
                if !mapping.isEmpty {
                    guard let seg = mapping.first(where: { !$0.isEmpty && $0.timeMapping.source.containsTime(t) }) else { continue }
                    t = CMTimeAdd(seg.timeMapping.target.start, CMTimeSubtract(t, seg.timeMapping.source.start))
                }
                if let (clip, index) = barcode(image) { frames.append(Frame(time: t.seconds, clip: clip, index: index)) } else { undecodable += 1 }
            }
            if reader.status == .failed { throw reader.error ?? NSError(domain: "analyze", code: 1) }
        }
        frames.sort { $0.time < $1.time }

        var bursts: [Burst] = []
        if let track = try await asset.loadTracks(withMediaType: .audio).first,
           let format = try await track.load(.formatDescriptions).first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            let rate = asbd.mSampleRate
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                                                                   AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? NSError(domain: "analyze", code: 2) }
            var mono: [Float] = [], firstTime: Double?
            var chunk: [Float] = []
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                guard let block = CMSampleBufferGetDataBuffer(sample) else { throw NSError(domain: "analyze", code: 3) }
                if firstTime == nil { firstTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds }
                let length = CMBlockBufferGetDataLength(block)
                guard length > 0, length.isMultiple(of: 2 * MemoryLayout<Float>.stride) else { throw NSError(domain: "analyze", code: 3) }
                let count = length / MemoryLayout<Float>.stride
                if chunk.count < count { chunk = [Float](repeating: 0, count: count) }
                guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk) == noErr else {
                    throw NSError(domain: "analyze", code: 3)
                }
                for i in stride(from: 0, to: count, by: 2) { mono.append(0.5 * (chunk[i] + chunk[i + 1])) }
            }
            if reader.status == .failed { throw reader.error ?? NSError(domain: "analyze", code: 2) }
            bursts = findBursts(mono: mono, rate: rate, origin: firstTime ?? 0)
        }
        return Result(frames: frames, bursts: bursts, duration: duration, undecodableFrames: undecodable)
    }

    /// Reads the 24 cells at the top of the image; nil if a cell is neither clearly black nor white.
    private static func barcode(_ buffer: CVPixelBuffer) -> (Int, Int)? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        let scale = Double(w) / Double(VerifyVideoMaker.width)
        let left = Double((VerifyVideoMaker.width - VerifyVideoMaker.cellWidth * VerifyVideoMaker.bits) / 2)
        var value = 0
        for b in 0..<VerifyVideoMaker.bits {
            let cx = Int((left + Double(b * VerifyVideoMaker.cellWidth + VerifyVideoMaker.cellWidth / 2)) * scale)
            let cy = Int(Double(VerifyVideoMaker.cellHeight / 2) * scale)
            guard cx >= 4, cy >= 4, cx + 4 < w, cy + 4 < CVPixelBufferGetHeight(buffer) else { return nil }
            var sum = 0
            for dy in -4...4 { for dx in -4...4 {
                let p = base.advanced(by: (cy + dy) * stride + (cx + dx) * 4).assumingMemoryBound(to: UInt8.self)
                sum += (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3
            } }
            let mean = sum / 81
            if mean > 70 && mean < 185 { return nil }
            value = (value << 1) | (mean >= 128 ? 1 : 0)
        }
        return (value >> 20, value & 0xFFFFF)
    }

    /// Onset time, loudest sample and frequency (zero crossings) of each tone burst in mono-averaged samples.
    /// The onset is where the sound first reaches 30% of the burst's own peak, so the faint pre-echo a lossy
    /// encoder smears ahead of a burst does not move it; the frequency is read from the middle of the burst.
    private static func findBursts(mono: [Float], rate: Double, origin: Double) -> [Burst] {
        let frames = mono.count
        let threshold: Float = 0.01
        let gap = Int(rate * 0.1)
        var result: [Burst] = []
        var i = 0
        while i < frames {
            guard abs(mono[i]) > threshold else { i += 1; continue }
            // extent of the burst: until the sound stays below the threshold for 10 ms
            var last = i, peak: Float = 0, j = i
            while j < frames, j - last < Int(rate * 0.01) {
                if abs(mono[j]) > threshold { last = j }
                peak = max(peak, abs(mono[j]))
                j += 1
            }
            var onset = i
            while onset < last, abs(mono[onset]) < 0.3 * peak { onset += 1 }
            let length = last - onset
            let from = onset + length / 4, to = onset + length * 3 / 4
            if to > from + Int(rate * 0.006), peak > 0.05 {
                var crossings = 0
                for k in (from + 1)...to where (mono[k - 1] < 0) != (mono[k] < 0) { crossings += 1 }
                let hz = Double(crossings) / 2 / (Double(to - from) / rate)
                let step = Int(((hz - 500) / 60).rounded())   // 500 + 60 * (burst % 8 + 8 * (clip - 1))
                if step >= 0 { result.append(Burst(time: origin + Double(onset) / rate, clip: step / 8 + 1, burst: step % 8, peak: peak)) }
            }
            i = max(last + gap, i + 1)
        }
        return result
    }

    /// A human-readable summary: which frame numbers appear in which runs, and how well the tone bursts line up with them.
    public static func summary(_ r: Result) -> String {
        var runs: [String] = []
        var i = 0
        while i < r.frames.count {
            var j = i
            while j + 1 < r.frames.count, r.frames[j + 1].clip == r.frames[i].clip, r.frames[j + 1].index == r.frames[j].index + 1 { j += 1 }
            runs.append("clip \(r.frames[i].clip) #\(r.frames[i].index)-\(r.frames[j].index) (\(j - i + 1) frames, from \(String(format: "%.3f", r.frames[i].time)) s)")
            i = j + 1
        }
        var offsets: [Double] = []
        for burst in r.bursts {
            if let frame = r.frames.min(by: { abs($0.time - burst.time) < abs($1.time - burst.time) }), frame.index % VerifyVideoMaker.burstEvery == 0,
               (frame.index / VerifyVideoMaker.burstEvery) % 8 == burst.burst { offsets.append(burst.time - frame.time) }
        }
        let mean = offsets.isEmpty ? 0 : offsets.reduce(0, +) / Double(offsets.count)
        let spread = (offsets.max() ?? 0) - (offsets.min() ?? 0)
        return String(format: "duration %.3f s, %d frames, %d bursts; sound vs picture: mean %.3f ms, spread %.3f ms over %d bursts\n  ", r.duration, r.frames.count, r.bursts.count, mean * 1000, spread * 1000, offsets.count) + runs.joined(separator: "\n  ")
    }
}
