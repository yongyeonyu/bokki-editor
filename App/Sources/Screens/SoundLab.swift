import AVFoundation
import BOKKICore

enum SoundLab {
    struct Report: Sendable {
        var peak = 0.0
        var rms = 0.0
        var hits = [Int]()
    }
    private struct Filter {
        var low = 0.0, mid = 0.0, envelope = 0.0, gain = 1.0
        mutating func process(_ x: Double, reduce: Bool, clarity: Bool) -> Float {
            low += 0.011 * (x - low)
            let high = x - low
            mid += 0.24 * (high - mid)
            envelope = max(abs(high), envelope * 0.99965)
            let goal = reduce ? min(1, max(0.12, (envelope - 0.002) / 0.016)) : 1
            gain += (goal - gain) * (goal < gain ? 0.00045 : 0.02)
            let y = (high + (clarity ? 0.38 * (high - mid) : 0)) * gain
            return Float(min(1, max(-1, y)))
        }
    }

    /// Stereo, 48 kHz. Accumulate both channels, without cancelling opposite phases.
    static func process(_ url: URL, range: CMTimeRange, to out: URL? = nil, reduce: Bool = false, clarity: Bool = false) async throws -> Report {
        let asset = AVURLAsset(url: url)
        let error = PhotoError.notFound
        let target = CMTimeConvertScale(range.duration, timescale: 48_000, method: .roundHalfAwayFromZero)
        guard target.isNumeric, target.value > 0 else { throw error }
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw error }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output), let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { throw error }
        reader.add(output)
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try out.map { try AVAudioFile(forWriting: $0, settings: settings) }
        guard reader.startReading() else { throw reader.error ?? error }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var filters = [Filter(), Filter()], report = Report(), buckets = [Double]()
        var total = 0.0, energy = 0.0, count = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = sample.dataBuffer else { throw error }
            let size = CMBlockBufferGetDataLength(block)
            guard size > 0, size % 8 == 0 else { throw error }
            var pcm = [Float](repeating: 0, count: size / 4)
            guard pcm.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: $0.baseAddress!) }) == 0 else { throw error }
            let buffer = file == nil ? nil : AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size / 8))
            let frames = min(size / 8, max(0, Int(target.value) - count / 2))
            guard frames > 0 else { continue }
            buffer?.frameLength = AVAudioFrameCount(frames)
            for (i, value) in pcm.prefix(frames * 2).enumerated() {
                let x = Double(value)
                report.peak = max(report.peak, abs(x))
                total += x * x
                energy += x * x
                count += 1
                if count % 960 == 0 { buckets.append(sqrt(energy / 960)); energy = 0 }
                if let planes = buffer?.floatChannelData {
                    planes[i % 2][i / 2] = reduce || clarity ? filters[i % 2].process(x, reduce: reduce, clarity: clarity) : value
                }
            }
            if let file {
                guard let buffer else { throw error }
                try file.write(from: buffer)
            }
        }
        guard reader.status == .completed, count > 0 else { throw reader.error ?? error }
        // 32 kHz AAC decoded to 48 kHz ended 23–25 frames early on macOS and 71 on iOS
        // Simulator. Pad up to 2 ms without decoding the next scene. Reject larger gaps.
        let missing = Int(target.value) - count / 2
        if let file, missing > 0 {
            try Task.checkCancellation()
            guard missing <= 96, let tail = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(missing)),
                  let channels = tail.floatChannelData else { throw error }
            tail.frameLength = AVAudioFrameCount(missing)
            for channel in 0..<2 {
                channels[channel].update(repeating: 0, count: missing)
            }
            try file.write(from: tail)
        }
        report.rms = sqrt(total / Double(count))
        report.hits = StudioAnalysis.onsets(buckets)
        return report
    }

    /// Offline suggestions, never a voice identity. Estimate pitch from several voiced windows of each cue.
    static func speakers(url: URL, ranges: [CMTimeRange]) async throws -> [String] {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let step = max(1, Int(rate / 8000)), hz = rate / Double(step)
        let length = Int(rate * 0.045)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(length)) else { return [] }
        var groups = [Double](), labels = [String]()
        for range in ranges {
            try Task.checkCancellation()
            var pitches = [Double]()
            for i in 1...12 {
                let t = range.start.seconds + range.duration.seconds * Double(i) / 13
                let offset = AVAudioFramePosition(t * rate)
                guard offset >= 0, offset + Int64(length) <= file.length else { continue }
                file.framePosition = offset
                try file.read(into: buffer, frameCount: AVAudioFrameCount(length))
                guard let p = buffer.floatChannelData?[0] else { continue }
                let x = stride(from: 0, to: Int(buffer.frameLength), by: step).map { Double(p[$0]) }
                guard x.count > 220 else { continue }
                var best = 0.55, pitch = 0.0
                for lag in Int(hz / 340)...Int(hz / 76) {
                    var aa = 0.0, bb = 0.0, ab = 0.0
                    for k in lag..<x.count {
                        aa += x[k] * x[k]
                        bb += x[k-lag] * x[k-lag]
                        ab += x[k] * x[k-lag]
                    }
                    guard aa > 0.002, bb > 0.002 else { continue }
                    let score = ab / sqrt(aa * bb) - 0.001 * Double(lag)
                    if score > best { best = score; pitch = hz / Double(lag) }
                }
                if pitch > 0 { pitches.append(log2(pitch)) }
            }
            guard pitches.count >= 3 else { labels.append(""); continue }
            let f = pitches.sorted()[pitches.count / 2]
            let nearest = groups.indices.min { abs(groups[$0] - f) < abs(groups[$1] - f) }
            if let nearest, abs(groups[nearest] - f) < 0.33 {
                groups[nearest] += 0.15 * (f - groups[nearest])
                labels.append(["A","B","C","D"][nearest])
            } else if groups.count < 4 {
                labels.append(["A","B","C","D"][groups.count])
                groups.append(f)
            } else { labels.append("") }
        }
        return labels
    }
}
