import AVFoundation
import Accelerate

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
        segment: CutSegment, grid: FrameGrid, outRange: CMTimeRange, label: String, references: [QualityVerifier.Reference]? = nil,
        ok: (String) -> Void, note: (String) -> Void, fail: (String) -> Void,
        edgeFail: ((String) -> Void)? = nil
    ) async throws {
        // `edgeFail` (a cut the fallback re-encoded on purpose) softens only an edge frame: one frame more or fewer than
        // the source's grid, or display times off by a hair. Hidden footage and the quality floor always fail.
        func edgeProblem(_ text: String) { if let edgeFail { edgeFail(text) } else { fail(text) } }
        let range = segment.range
        let inRange = grid.frameTimes(in: range)
        // the rendered length is a whole number of ticks, so the effective speed differs from the nominal one by a hair
        let effective = segment.sourceDuration.seconds / segment.duration.seconds
        var expected: [Double] = []
        if segment.speed > 1 {
            while case let offset = Renderer.keptIndex(expected.count, speed: segment.speed), offset < inRange.count {
                expected.append(CMTimeSubtract(inRange[inRange.startIndex + offset], range.start).seconds / effective)
            }
        } else {
            expected = inRange.map { CMTimeSubtract($0, range.start).seconds / effective }
        }
        let mapping = MediaEditIndex(segments: try await outputTrack.load(.segments))
        let read = try await videoTiming(asset: output, track: outputTrack, range: outRange, origin: outRange.start, mapping: mapping, startSlack: 1.0 / 600 + 0.0001)
        var worst = 0.0
        if read.shown.count != expected.count {
            let message = "\(label): " + tr("re-encoded cut has \(read.shown.count) frames, expected \(expected.count)", "재인코딩한 컷의 프레임이 \(read.shown.count)개입니다 (예상 \(expected.count)개)")
            guard abs(read.shown.count - expected.count) <= 1 else { fail(message); return }
            edgeProblem(message)
        } else {
            for (want, frame) in zip(expected, read.shown) { worst = max(worst, abs(frame.seconds - want)) }
            if worst > renderedTimeTolerance {
                let message = "\(label): " + String(format: tr("re-encoded frame display time is off by up to %.3f ms", "재인코딩한 프레임 표시 시각이 최대 %.3fms 어긋남"), worst * 1000)
                // more than a frame off is a wrong picture, not an edge
                let frame = expected.count > 1 ? (expected[expected.count - 1] - expected[0]) / Double(expected.count - 1) : 1.0 / 30
                guard worst <= frame else { fail(message); return }
                edgeProblem(message)
            }
        }
        guard read.hiddenCount == 0 else {
            fail("\(label): " + tr("deleted footage remains hidden in the file (\(read.hiddenCount) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(read.hiddenCount)프레임)"))
            return
        }
        // Measured on the finished file: against the reference frames the export captured while rendering (a long sped-up
        // cut), or frame by frame against the source when that is affordable. A long sped-up cut verified on its own, without
        // an export's references (the command line's --verify of an existing file), is checked for frames and times only.
        let stats: QualityVerifier.Stats
        if let references, !references.isEmpty {
            stats = try await QualityVerifier.compare(references: references, output: output, outputRange: outRange)
        } else if segment.speed <= 1 || inRange.count <= QualityVerifier.fullCompareLimit {
            stats = try await QualityVerifier.psnr(source: src, sourceRange: range, output: output, outputRange: outRange, speed: segment.speed)
        } else {
            note("\(label): " + String(format: tr("re-encoded at %.2f×: %d frames, display times within %.2f ms; picture quality not compared (no reference frames)",
                                                  "%.2f배속으로 재인코딩: %d프레임, 표시 시각 오차 %.2fms 이내; 화질은 비교하지 않음 (기준 프레임 없음)"), segment.speed, expected.count, worst * 1000))
            return
        }
        let text = "\(label): " + String(format: tr(
            "re-encoded at %.2f×: %d frames, display times within %.2f ms, SSIM avg %.4f (min %.4f), PSNR avg %.1f dB (min %.1f dB)%@",
            "%.2f배속으로 재인코딩: %d프레임, 표시 시각 오차 %.2fms 이내, SSIM 평균 %.4f (최저 %.4f), PSNR 평균 %.1f dB (최저 %.1f dB)%@"),
            segment.speed, expected.count, worst * 1000, stats.averageSSIM, stats.minimumSSIM, stats.averagePSNR, stats.minimumPSNR,
            stats.sampled ? tr(" on a sample of \(stats.frames) frames", " (표본 \(stats.frames)프레임)") : "")
        if QualityVerifier.passes(stats) { note(text) } else { fail(text + " — " + tr("below the quality floor", "화질 기준 미달")) }
    }

    /// A clip re-encoded to the first clip's size and frame rate: the number of frames and their times are fixed by
    /// that frame rate, nothing may be hidden. The picture itself cannot be compared pixel by pixel (the size changed).
    static func checkConformedVideo(
        output: AVAsset, outputTrack: AVAssetTrack, segment: CutSegment, firstVideo: AVAssetTrack, frameRate chosenRate: Double? = nil, outRange: CMTimeRange, label: String,
        ok: (String) -> Void, note: (String) -> Void, fail: (String) -> Void
    ) async throws {
        var fps = Double(try await firstVideo.load(.nominalFrameRate))
        if let chosenRate { fps = chosenRate }
        let frameSeconds = ConformTarget.frameDuration(fps: fps).seconds
        let expected = segment.duration.seconds / frameSeconds
        let mapping = MediaEditIndex(segments: try await outputTrack.load(.segments))
        let read = try await videoTiming(asset: output, track: outputTrack, range: outRange, origin: outRange.start, mapping: mapping, startSlack: 1.0 / 600 + 0.0001)
        // The compositor may skip repeated pictures, but the writer now fills every tick.
        // Allow one partial frame at the cut boundary.
        guard abs(Double(read.shown.count) - expected) <= 1.01, !read.shown.isEmpty else {
            fail("\(label): " + tr("converted cut has \(read.shown.count) frames, about \(Int(expected.rounded())) expected", "변환한 컷의 프레임이 \(read.shown.count)개입니다 (약 \(Int(expected.rounded()))개 예상)"))
            return
        }
        var worst = 0.0
        // every frame must sit on the target frame grid, and the first one at the very start of the cut
        for frame in read.shown {
            let k = (frame.seconds / frameSeconds).rounded()
            worst = max(worst, abs(frame.seconds - k * frameSeconds))
        }
        if let first = read.shown.first, first.seconds > 2 * frameSeconds + 0.002 {
            fail("\(label): " + String(format: tr("the converted cut starts %.1f ms late", "변환한 컷이 %.1fms 늦게 시작합니다"), first.seconds * 1000)); return
        }
        guard worst <= renderedTimeTolerance else {
            fail("\(label): " + String(format: tr("converted frame display time is off by up to %.3f ms", "변환한 프레임 표시 시각이 최대 %.3fms 어긋남"), worst * 1000))
            return
        }
        guard read.hiddenCount == 0 else {
            fail("\(label): " + tr("deleted footage remains hidden in the file (\(read.hiddenCount) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(read.hiddenCount)프레임)"))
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
        // Where the output really has sound inside this cut (its edits; an empty edit is a gap, not sound). The reader
        // would otherwise hand out silence for the gap and the sound would look as long as the picture.
        let outEdits = try await outTrack.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
        let outSound = outEdits.map { $0.intersection(outRange) }.filter { !$0.isEmpty }
        let outSoundSeconds = outSound.reduce(0.0) { $0 + $1.duration.seconds }
        let outSoundRange = outSound.first.map { CMTimeRange(start: $0.start, end: outSound.last!.end) } ?? outRange
        // Each side is decoded with its own channel count and folded to mono as the mean of its channels, so a stereo
        // clip joined to a mono reference (or a mono clip to a stereo one) is compared on equal terms: the renderer
        // folds (L + R) / 2 and spreads a mono voice to both channels unchanged.
        let outChannels = try await Renderer.channelCount(of: outTrack)
        let outSettings = pcmSettings(sampleRate: rate, channels: outChannels)
        // the last cut of the file may carry the encoder's final AAC packet (up to 1024 samples) past the last picture
        let outTrackEnd = try await outTrack.load(.timeRange).end
        let atFileEnd = CMTimeCompare(outRange.end, CMTimeSubtract(outTrackEnd, CMTime(seconds: 0.06, preferredTimescale: 600))) >= 0

        return try await Task.detached(priority: .utility) { () -> RenderedAudioResult in
            guard let a = PCMStream(asset: src, track: srcTrack, range: segment.range, settings: settings),
                  let b = PCMStream(asset: out, track: outTrack, range: outSoundRange, settings: outSettings) else { return .notDecodable }
            let hop = max(Int(rate * (speed == 1 ? 0.001 : 0.005)), 1)
            let ea = envelope(a, hop: hop, channels: channels, downmix: true), eb = envelope(b, hop: hop, channels: outChannels, downmix: true)

            // Length: the sound must fill the same time as the picture.
            // The source's sound may begin a hair after the picture or end before it; only what exists is re-encoded.
            let present = sourceAudioRange
            let covered = present.map { segment.range.intersection($0) }.map { $0.isEmpty ? 0 : $0.duration.seconds } ?? segment.sourceDuration.seconds
            let expectedSeconds = covered * segment.duration.seconds / segment.sourceDuration.seconds
            let outSeconds = outSoundSeconds
            let delta = outSeconds - expectedSeconds
            debugLog("rendered audio: source \(Double(ea.samples) / rate) s in range, covered \(covered), expected \(expectedSeconds), output \(outSeconds), segment.duration \(segment.duration.seconds)")
            // the time stretcher can leave a short silent tail; it grows with the slow-down factor
            var allowed = speed == 1 ? 0.005 : 0.03 * max(1, 1 / speed)
            if atFileEnd, delta > 0 { allowed = max(allowed, 1100 / rate) }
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
            } else if segment.hasFade {
                level = 0   // a fade changes the overall level on purpose; the alignment below still holds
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
                                   b: PCMStream(asset: out, track: outTrack, range: outSoundRange, settings: outSettings), channels: channels, channelsB: outChannels, rate: rate)
                // The file keeps times in whole movie ticks, so a sound can sit up to one tick (rate / ticks samples) off the plan.
                let movieTicks = Double(max(try await out.load(.duration).timescale, 1))
                let lagLimit = max(renderedLagTolerance, Int((rate / movieTicks).rounded(.up)))
                if let lag {
                    if abs(lag) > lagLimit { return .failed(tr("sound is shifted by \(lag) samples", "소리가 \(lag)샘플 밀렸습니다")) }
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

    /// RMS per `hop` sample frames (all channels averaged, or of the channels' mean when `downmix`), plus overall RMS
    /// and length in sample frames.
    private static func envelope(_ stream: PCMStream, hop: Int, channels: Int, downmix: Bool = false) -> Envelope {
        var values: [Float] = [], total = 0.0, frames = 0
        while true {
            let chunk = stream.take(hop * channels)
            if chunk.isEmpty { break }
            var sum = 0.0
            let n = chunk.count / channels
            if downmix, channels > 1 {
                for f in 0..<n {
                    var m = 0.0
                    for c in 0..<channels { m += Double(chunk[f * channels + c]) }
                    m /= Double(channels)
                    sum += m * m
                }
                total += sum; frames += n
                values.append(Float((sum / Double(max(n, 1))).squareRoot()))
            } else {
                for s in chunk { sum += Double(s) * Double(s) }
                total += sum; frames += n
                values.append(Float((sum / Double(chunk.count)).squareRoot()))
            }
            if chunk.count < hop * channels { break }
        }
        let divisor = downmix ? Double(frames) : Double(frames * channels)
        return Envelope(values: values, rms: frames > 0 ? (total / divisor).squareRoot() : 0, samples: frames)
    }

    /// Sample-level shift of `b` against `a` (positive = `b` is later), measured on the loudest 250 ms of the first 30 s.
    /// Nil when the sound is too quiet to measure.
    private static func alignment(a: PCMStream?, b: PCMStream?, channels: Int, channelsB: Int? = nil, rate: Double) -> Int? {
        guard let a, let b else { return nil }
        let span = Int(rate * 30)
        func mono(_ s: PCMStream, _ channels: Int) -> [Float] {
            let raw = s.take(span * channels)
            return stride(from: 0, to: raw.count - channels + 1, by: channels).map { i in
                var v: Float = 0
                for c in 0..<channels { v += raw[i + c] }
                return v / Float(channels)
            }
        }
        let x = mono(a, channels), y = mono(b, channelsB ?? channels)
        let window = Int(rate * 0.25), maxLag = Int(rate * 0.025)
        let n = min(x.count, y.count)
        guard window >= 4, n > window + 2 * maxLag + 1 else { return nil }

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

        return renderedLag(x, y, start: bestStart, window: window, maxLag: maxLag)
    }

    // Only promote the winning window and its search margins to Double.
    // Compare every sample at every lag, in order, including both endpoints.
    static func renderedLag(_ x: [Float], _ y: [Float], start: Int, window: Int, maxLag: Int) -> Int? {
        guard window > 0, maxLag >= 0, start >= maxLag,
              start <= x.count - window, start <= y.count - window - maxLag else { return nil }
        let source = x[start..<(start + window)].map(Double.init)
        let output = y[(start - maxLag)..<(start + window + maxLag)].map(Double.init)
        let count = vDSP_Length(window)
        var bestLag = 0, bestScore = -Double.infinity
        source.withUnsafeBufferPointer { xp in
            output.withUnsafeBufferPointer { yp in
                guard let base = xp.baseAddress, let samples = yp.baseAddress else { return }
                for lag in -maxLag...maxLag {
                    let candidate = samples.advanced(by: maxLag + lag)
                    var dot = 0.0, energy = 0.0
                    vDSP_dotprD(base, 1, candidate, 1, &dot, count)
                    vDSP_svesqD(candidate, 1, &energy, count)
                    let score = dot / max(energy.squareRoot(), 1e-12)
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
