import AVFoundation

/// Checks for segments that were re-encoded (speed change, volume change, forced fallback). They can never be
/// byte-identical, so instead of hashes these checks prove: same frame count, display times exactly where the
/// speed says they must be, nothing hidden, picture quality above the floor, and sound that is level-correct,
/// as long as the picture, and aligned with the source (sample-level at normal speed).
extension CutVerifier {
    /// Largest accepted error of a re-encoded frame's display time (media timescales round to ~1 ms).
    static let renderedTimeTolerance = 0.002
    /// Largest accepted level difference of re-encoded sound, in dB.
    static let renderedLevelTolerance = 1.5
    /// Largest accepted shift of re-encoded sound at normal speed, in samples.
    static let renderedLagTolerance = 2

    static func checkRenderedVideo(
        src: AVAsset, sourceTrack: AVAssetTrack, output: AVAsset, outputTrack: AVAssetTrack,
        segment: CutSegment, grid: FrameGrid, outRange: CMTimeRange, label: String,
        ok: (String) -> Void, note: (String) -> Void, fail: (String) -> Void
    ) async throws {
        let range = segment.range
        let inRange = grid.times.filter { CMTimeCompare($0, range.start) >= 0 && CMTimeCompare($0, range.end) < 0 }
        var kept = Array(inRange.indices)
        if segment.speed > 1 {
            kept = []
            while case let i = Renderer.keptIndex(kept.count, speed: segment.speed), i < inRange.count { kept.append(i) }
        }
        // the rendered length is a whole number of ticks, so the effective speed differs from the nominal one by a hair
        let effective = segment.sourceDuration.seconds / segment.duration.seconds
        let expected = kept.map { CMTimeSubtract(inRange[$0], range.start).seconds / effective }
        let mapping = try await outputTrack.load(.segments)
        let read = try await videoFrames(asset: output, track: outputTrack, range: outRange, origin: outRange.start, mapping: mapping)
        guard read.shown.count == expected.count else {
            fail("\(label): " + tr("re-encoded cut has \(read.shown.count) frames, expected \(expected.count)", "재인코딩한 컷의 프레임이 \(read.shown.count)개입니다 (예상 \(expected.count)개)"))
            return
        }
        var worst = 0.0
        for (want, frame) in zip(expected, read.shown) { worst = max(worst, abs(frame.time.seconds - want)) }
        guard worst <= renderedTimeTolerance else {
            fail("\(label): " + String(format: tr("re-encoded frame display time is off by up to %.3f ms", "재인코딩한 프레임 표시 시각이 최대 %.3fms 어긋남"), worst * 1000))
            return
        }
        guard read.hiddenHashes.isEmpty else {
            fail("\(label): " + tr("deleted footage remains hidden in the file (\(read.hiddenHashes.count) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(read.hiddenHashes.count)프레임)"))
            return
        }
        let stats = try await QualityVerifier.psnr(source: src, sourceRange: range, output: output, outputRange: outRange,
                                                   speed: segment.speed)
        let text = "\(label): " + String(format: tr(
            "re-encoded at %.2f×: %d frames, display times within %.2f ms, PSNR avg %.1f dB (min %.1f dB)",
            "%.2f배속으로 재인코딩: %d프레임, 표시 시각 오차 %.2fms 이내, PSNR 평균 %.1f dB (최저 %.1f dB)"),
            segment.speed, stats.frames, worst * 1000, stats.averagePSNR, stats.minimumPSNR)
        if QualityVerifier.passes(stats) { note(text) } else { fail(text + " — " + tr("below the quality floor", "화질 기준 미달")) }
    }

    /// A clip re-encoded to the first clip's size and frame rate: the number of frames and their times are fixed by
    /// that frame rate, nothing may be hidden. The picture itself cannot be compared pixel by pixel (the size changed).
    static func checkConformedVideo(
        output: AVAsset, outputTrack: AVAssetTrack, segment: CutSegment, firstVideo: AVAssetTrack, outRange: CMTimeRange, label: String,
        ok: (String) -> Void, note: (String) -> Void, fail: (String) -> Void
    ) async throws {
        let fps = Double(try await firstVideo.load(.nominalFrameRate))
        let frameSeconds = ConformTarget.frameDuration(fps: fps).seconds
        let expected = segment.duration.seconds / frameSeconds
        let mapping = try await outputTrack.load(.segments)
        let read = try await videoFrames(asset: output, track: outputTrack, range: outRange, origin: outRange.start, mapping: mapping)
        // Footage that does not deliver a frame every tick (screen recordings) gives fewer frames, never more.
        guard Double(read.shown.count) <= expected + 1.01, !read.shown.isEmpty else {
            fail("\(label): " + tr("converted cut has \(read.shown.count) frames, at most \(Int(expected.rounded())) expected", "변환한 컷의 프레임이 \(read.shown.count)개입니다 (최대 \(Int(expected.rounded()))개 예상)"))
            return
        }
        var worst = 0.0
        // every frame must sit on the target frame grid, and the first one at the very start of the cut
        for frame in read.shown {
            let k = (frame.time.seconds / frameSeconds).rounded()
            worst = max(worst, abs(frame.time.seconds - k * frameSeconds))
        }
        if let first = read.shown.first, first.time.seconds > 2 * frameSeconds + 0.002 {
            fail("\(label): " + String(format: tr("the converted cut starts %.1f ms late", "변환한 컷이 %.1fms 늦게 시작합니다"), first.time.seconds * 1000)); return
        }
        guard worst <= renderedTimeTolerance else {
            fail("\(label): " + String(format: tr("converted frame display time is off by up to %.3f ms", "변환한 프레임 표시 시각이 최대 %.3fms 어긋남"), worst * 1000))
            return
        }
        guard read.hiddenHashes.isEmpty else {
            fail("\(label): " + tr("deleted footage remains hidden in the file (\(read.hiddenHashes.count) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(read.hiddenHashes.count)프레임)"))
            return
        }
        note("\(label): " + String(format: tr("re-encoded to match the first video: %d frames at %.2f fps, display times within %.2f ms (picture quality isn't measured because the size or frame rate changed)", "첫 영상에 맞춰 재인코딩: %d프레임, %.2f fps, 표시 시각 오차 %.2fms 이내 (크기나 프레임레이트가 바뀌어 화질은 측정하지 않음)"), read.shown.count, fps, worst * 1000))
    }

    enum RenderedAudioResult {
        case checked(level: Double, lagSamples: Int?, durationDelta: Double)
        case failed(String)
        case notDecodable
    }

    /// Compares re-encoded sound with its source: length, level (against the volume setting) and alignment.
    static func checkRenderedAudio(
        src: AVAsset, srcTrack: AVAssetTrack, out: AVAsset, outTrack: AVAssetTrack,
        segment: CutSegment, outRange: CMTimeRange
    ) async throws -> RenderedAudioResult {
        guard let format = try await srcTrack.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              let decodable = try await Renderer.decodableAudioTrack(in: [srcTrack]), decodable.trackID == srcTrack.trackID else { return .notDecodable }
        let channels = min(max(Int(asbd.mChannelsPerFrame), 1), 2)
        let rate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000
        let settings = pcmSettings(sampleRate: rate, channels: channels)
        let speed = segment.speed, volume = segment.volume
        let mapped = try await srcTrack.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
        let sourceAudioRange: CMTimeRange? = mapped.isEmpty ? nil : CMTimeRange(start: mapped.first!.start, end: mapped.last!.end)

        return try await Task.detached(priority: .utility) { () -> RenderedAudioResult in
            guard let a = PCMStream(asset: src, track: srcTrack, range: segment.range, settings: settings),
                  let b = PCMStream(asset: out, track: outTrack, range: outRange, settings: settings) else { return .notDecodable }
            let hop = max(Int(rate * (speed == 1 ? 0.001 : 0.005)), 1)
            let ea = envelope(a, hop: hop, channels: channels), eb = envelope(b, hop: hop, channels: channels)

            // Length: the sound must fill the same time as the picture.
            // The source's sound may begin a hair after the picture or end before it; only what exists is re-encoded.
            let present = sourceAudioRange
            let covered = present.map { segment.range.intersection($0) }.map { $0.isEmpty ? 0 : $0.duration.seconds } ?? segment.sourceDuration.seconds
            let expectedSeconds = covered * segment.duration.seconds / segment.sourceDuration.seconds
            let outSeconds = Double(eb.samples) / rate
            let delta = outSeconds - expectedSeconds
            debugLog("rendered audio: source \(Double(ea.samples) / rate) s in range, covered \(covered), expected \(expectedSeconds), output \(outSeconds), segment.duration \(segment.duration.seconds)")
            // the time stretcher can leave a short silent tail; it grows with the slow-down factor
            var allowed = speed == 1 ? 0.005 : 0.03 * max(1, 1 / speed)
            // when the source sound ends before the cut does, the stretcher's flush leaves up to ~0.15 s of decay after it
            if speed != 1, let present = sourceAudioRange, CMTimeCompare(present.end, segment.range.end) < 0, delta > 0 { allowed = 0.15 }
            if abs(delta) > allowed {
                return .failed(String(format: tr("sound length is off by %+.1f ms", "소리 길이가 %+.1fms 어긋남"), delta * 1000))
            }

            // (Almost) silent sound, below about -50 dBFS: encoder noise would dominate any level or alignment measurement.
            if ea.rms < 0.003 { return .checked(level: .nan, lagSamples: nil, durationDelta: delta) }

            // Level: RMS of the output against the source times the volume.
            let level: Double
            if volume == 0 {
                guard eb.rms < 1e-4 else { return .failed(tr("muted sound is not silent", "음소거한 소리가 무음이 아닙니다")) }
                return .checked(level: 0, lagSamples: nil, durationDelta: delta)
            }
            if ea.rms < 0.003 {
                level = 0   // (almost) silent source, below about -50 dBFS: the encoder's own noise would dominate any comparison
            } else {
                level = 20 * log10(max(eb.rms, 1e-9) / (ea.rms * volume))
                // a time stretcher changes loudness by a few dB; at other speeds this only catches silence or clipping
                if abs(level) > (speed == 1 ? renderedLevelTolerance : 10.0) {
                    return .failed(String(format: tr("sound level is off by %+.1f dB", "소리 크기가 %+.1f dB 어긋남"), level))
                }
            }

            // Alignment.
            if speed == 1 {
                let lag = alignment(a: PCMStream(asset: src, track: srcTrack, range: segment.range, settings: settings),
                                   b: PCMStream(asset: out, track: outTrack, range: outRange, settings: settings), channels: channels, rate: rate)
                if let lag {
                    if abs(lag) > renderedLagTolerance { return .failed(tr("sound is shifted by \(lag) samples", "소리가 \(lag)샘플 밀렸습니다")) }
                    return .checked(level: level, lagSamples: lag, durationDelta: delta)
                }
                return .checked(level: level, lagSamples: nil, durationDelta: delta)
            }
            // Retimed sound: compare loudness envelopes (the source's, stretched) and allow a few ms.
            // The stretcher re-synthesises the sound, so the envelopes only roughly agree; a weak match proves nothing
            // either way (the retiming itself is applied to picture and sound together), a strong match must be near zero.
            let (lag, score) = envelopeLag(source: ea.values, output: eb.values, speed: speed)
            let lagMs = Double(lag) * Double(hop) / rate * 1000
            if score > 0.7, abs(lagMs) > 100 { return .failed(String(format: tr("retimed sound is shifted by %.0f ms", "배속 소리가 %.0fms 밀렸습니다"), lagMs)) }
            return .checked(level: level, lagSamples: nil, durationDelta: delta)
        }.value
    }

    // MARK: - Helpers

    struct Envelope { var values: [Float]; var rms: Double; var samples: Int }

    /// RMS per `hop` sample frames (all channels averaged), plus overall RMS and length in sample frames.
    private static func envelope(_ stream: PCMStream, hop: Int, channels: Int) -> Envelope {
        var values: [Float] = [], total = 0.0, frames = 0
        while true {
            let chunk = stream.take(hop * channels)
            if chunk.isEmpty { break }
            var sum = 0.0
            for s in chunk { sum += Double(s) * Double(s) }
            total += sum; frames += chunk.count / channels
            values.append(Float((sum / Double(chunk.count)).squareRoot()))
            if chunk.count < hop * channels { break }
        }
        return Envelope(values: values, rms: frames > 0 ? (total / Double(frames * channels)).squareRoot() : 0, samples: frames)
    }

    /// Sample-level shift of `b` against `a` (positive = `b` is later), measured on the loudest 250 ms of the first 30 s.
    /// Nil when the sound is too quiet to measure.
    private static func alignment(a: PCMStream?, b: PCMStream?, channels: Int, rate: Double) -> Int? {
        guard let a, let b else { return nil }
        let span = Int(rate * 30)
        func mono(_ s: PCMStream) -> [Float] {
            let raw = s.take(span * channels)
            return stride(from: 0, to: raw.count - channels + 1, by: channels).map { i in
                var v: Float = 0
                for c in 0..<channels { v += raw[i + c] }
                return v / Float(channels)
            }
        }
        let x = mono(a), y = mono(b)
        let window = Int(rate * 0.25), maxLag = Int(rate * 0.025)
        let n = min(x.count, y.count)
        guard n > window + 2 * maxLag + 1 else { return nil }

        // loudest window (steps of a quarter window)
        var bestStart = -1, bestEnergy = 0.0
        var start = maxLag
        while start + window + maxLag < n {
            var e = 0.0
            for i in start..<(start + window) { e += Double(x[i]) * Double(x[i]) }
            if e > bestEnergy { bestEnergy = e; bestStart = start }
            start += window / 4
        }
        guard bestStart >= 0, (bestEnergy / Double(window)).squareRoot() > 1e-3 else { return nil }

        var bestLag = 0, bestScore = -Double.infinity
        x.withUnsafeBufferPointer { xp in
            y.withUnsafeBufferPointer { yp in
                for lag in -maxLag...maxLag {
                    var dot = 0.0, ey = 0.0
                    for i in bestStart..<(bestStart + window) {
                        let yv = Double(yp[i + lag])
                        dot += Double(xp[i]) * yv; ey += yv * yv
                    }
                    let score = dot / max(ey.squareRoot(), 1e-12)
                    if score > bestScore { bestScore = score; bestLag = lag }
                }
            }
        }
        return bestLag
    }

    /// Hop-sized shift between the source envelope (stretched by `speed`) and the output envelope, by correlation.
    private static func envelopeLag(source: [Float], output: [Float], speed: Double) -> (Int, Double) {
        let n = output.count
        guard n > 40 else { return (0, 0) }
        let expected = (0..<n).map { i -> Float in
            let t = Double(i) * speed
            let k = min(Int(t), source.count - 1)
            return source[max(k, 0)]
        }
        var best = 0, bestScore = -Double.infinity
        for lag in -16...16 {
            var dot = 0.0, ea = 0.0, eb = 0.0
            for i in 16..<(n - 16) {
                let x = Double(expected[i]), y = Double(output[i + lag])
                dot += x * y; ea += x * x; eb += y * y
            }
            let score = dot / max((ea * eb).squareRoot(), 1e-12)
            if score > bestScore { bestScore = score; best = lag }
        }
        return (best, bestScore)
    }
}
