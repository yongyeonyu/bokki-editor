import AVFoundation

/// Mixes sound layers (music, a video's sound) over the sound of an exported file. The picture and every other track are passed
/// through exactly as they are (the same passthrough assembly the export itself uses); only the audio track is replaced by one
/// continuous re-encoded mix: the file's own sound at its volume plus every layer at its place, volume and fades.
public enum AudioMix {
    public struct Report: Sendable {
        public var ok: Bool
        public var details: [String]
        public var failures: [String]
    }

    /// The segments that have sound that can be mixed, and a note for each one that has none (a silent video is left out, not an error).
    public static func mixable(_ audio: [AudioSegment], provider: SourceAssetProvider = FileSourceProvider()) async -> (segments: [AudioSegment], notes: [String]) {
        let assets = SourceAssets(provider: provider)
        var kept: [AudioSegment] = [], notes: [String] = []
        for segment in audio {
            if let asset = try? await assets.asset(for: segment.source),
               let tracks = try? await asset.loadTracks(withMediaType: .audio),
               (try? await Renderer.decodableAudioTrack(in: tracks)) != nil {
                kept.append(segment)
            } else {
                notes.append(tr("\(segment.source.displayName) has no sound that can be mixed, so it was left out.", "\(segment.source.displayName)에는 섞을 수 있는 소리가 없어 제외했습니다."))
            }
        }
        return (kept, notes)
    }

    /// What `apply` did. `mixed` is false when no layer turned out to have sound — then `destination` was not written and
    /// the caller keeps the file it passed in. A silent video added as a sound layer is a note, never a failure: the
    /// export itself is fine, only the extra layer is missing.
    public struct MixResult: Sendable {
        public var mixed: Bool
        public var notes: [String]
        /// How many layers went into the mix (0 when nothing was mixed).
        public var layers: Int
        public init(mixed: Bool, notes: [String] = [], layers: Int = 0) {
            self.mixed = mixed
            self.notes = notes
            self.layers = layers
        }
    }

    /// `exported` is the verified export (picture and its sound). The result at `destination` has the same picture and the mixed sound.
    public static func apply(
        exported: URL, audio: [AudioSegment], to destination: URL, container: OutputContainer = .mov,
        provider: SourceAssetProvider = FileSourceProvider(), progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> MixResult {
        guard !audio.isEmpty else { return MixResult(mixed: false) }
        // the destination is replaced; it must never be the export it is made from
        guard exported.standardizedFileURL != destination.standardizedFileURL else {
            throw CoreError(tr("The mixed file can't replace the export it is made from.", "섞은 파일로 원본 내보내기를 덮어쓸 수 없습니다."))
        }
        let src = AVURLAsset(url: exported)
        let assets = SourceAssets(provider: provider)
        let duration = try await src.load(.duration)
        var notes: [String] = []

        let baseAudio = try await Renderer.decodableAudioTrack(in: try await src.loadTracks(withMediaType: .audio))
        var layers: [(track: AVAssetTrack, asset: AVAsset, segment: AudioSegment)] = []
        for segment in audio {
            let asset = try await assets.asset(for: segment.source)
            guard let track = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) else {
                notes.append(tr("\(segment.source.displayName) has no sound that can be mixed, so it was left out.", "\(segment.source.displayName)에는 섞을 수 있는 소리가 없어 제외했습니다."))
                continue
            }
            layers.append((track, asset, segment))
        }
        guard !layers.isEmpty else {
            notes.append(tr("Nothing could be mixed, so the picture was kept as it is.", "섞을 수 있는 소리가 없어 영상만 남겼습니다."))
            return MixResult(mixed: false, notes: notes)
        }

        // 1. the mix: the file's sound and the layers on one composition, read through an audio mix, written once as AAC
        let mixComposition = AVMutableComposition()
        var parameters: [AVMutableAudioMixInputParameters] = []
        var tracks: [AVMutableCompositionTrack] = []
        if let baseAudio, let track = mixComposition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let range = try await baseAudio.load(.timeRange)
            try track.insertTimeRange(range, of: baseAudio, at: range.start)
            tracks.append(track)
            parameters.append(AVMutableAudioMixInputParameters(track: track))
        }
        for layer in layers {
            guard let track = mixComposition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let at = layer.segment.outputStart.cmTime
            var range = layer.segment.range
            if let sound = try await FrameGrid.soundRange(of: layer.asset) { range = range.intersection(sound) }
            // never past the end of the file
            let room = CMTimeSubtract(duration, CMTimeAdd(at, CMTimeSubtract(range.start, layer.segment.start.cmTime)))
            let shift = CMTimeSubtract(range.start, layer.segment.start.cmTime)
            guard !range.isEmpty, CMTimeCompare(room, .zero) > 0 else { continue }
            let length = CMTimeMinimum(range.duration, room)
            let placed = CMTimeAdd(at, shift)
            debugLog("mix layer: range \(range.start.seconds)+\(range.duration.seconds) segment.start \(layer.segment.start.seconds) shift \(shift.seconds) placed \(placed.seconds) length \(CMTimeMinimum(range.duration, room).seconds)")
            try track.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: layer.track, at: placed)
            let p = AVMutableAudioMixInputParameters(track: track)
            let gain = Float(layer.segment.volume)
            p.setVolume(gain, at: .zero)
            let fadeIn = min(layer.segment.fadeIn, length.seconds / 2), fadeOut = min(layer.segment.fadeOut, length.seconds / 2)
            if fadeIn > 0 { p.setVolumeRamp(fromStartVolume: 0, toEndVolume: gain, timeRange: CMTimeRange(start: placed, duration: CMTime(seconds: fadeIn, preferredTimescale: 600))) }
            if fadeOut > 0 {
                let from = CMTimeSubtract(CMTimeAdd(placed, length), CMTime(seconds: fadeOut, preferredTimescale: 600))
                p.setVolumeRamp(fromStartVolume: gain, toEndVolume: 0, timeRange: CMTimeRange(start: from, duration: CMTime(seconds: fadeOut, preferredTimescale: 600)))
            }
            tracks.append(track)
            parameters.append(p)
        }
        guard !tracks.isEmpty else { throw CoreError(tr("Nothing to mix.", "섞을 소리가 없습니다.")) }

        // the sound format: the file's own when it has sound (so the output keeps one format), else the first layer's
        let formatSource = baseAudio ?? layers[0].track
        var (pcm, write) = try await Renderer.audioSettings(for: formatSource)
        // always stereo: layers are usually stereo, and a mono file mixed down to mono would no longer be the sum the verification expects
        pcm[AVNumberOfChannelsKey] = 2
        write[AVNumberOfChannelsKey] = 2
        if write[AVFormatIDKey] as? UInt32 == kAudioFormatMPEG4AAC { write[AVEncoderBitRateKey] = max(write[AVEncoderBitRateKey] as? Int ?? 0, 128_000) }
        let mixed = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-mix-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: mixed) }
        let reader = try AVAssetReader(asset: mixComposition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: pcm)
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        out.audioMix = mix
        reader.add(out)
        try? FileManager.default.removeItem(at: mixed)
        let writer = try AVAssetWriter(outputURL: mixed, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the sound.", "소리를 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start mixing.", "소리 섞기를 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        await Renderer.pump(pairs: [(input, out)], videoInput: nil, counter: Reencoder.FrameCounter(), keepVideo: nil, padAudioUntil: duration, trimAudioAt: duration)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the sound.", "소리를 읽지 못했습니다.")) }
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Mixing the sound failed.", "소리 섞기에 실패했습니다.")) }
        progress(0.5)

        // 2. the file again: every track but the sound as it was, the sound from the mix, written by the same passthrough as the export
        let final = AVMutableComposition()
        for track in try await src.load(.tracks) where track.mediaType != .audio {
            guard let copy = final.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            if track.mediaType == .video {
                copy.preferredTransform = try await track.load(.preferredTransform)
                copy.naturalTimeScale = try await track.load(.naturalTimeScale)
            }
            if let tag = try? await track.load(.extendedLanguageTag) { copy.extendedLanguageTag = tag }
            let range = try await track.load(.timeRange)
            try copy.insertTimeRange(range, of: track, at: range.start)
        }
        let mixedAsset = AVURLAsset(url: mixed)
        if let mixedTrack = try await mixedAsset.loadTracks(withMediaType: .audio).first, let copy = final.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let range = try await mixedTrack.load(.timeRange)
            try copy.insertTimeRange(CMTimeRange(start: range.start, duration: CMTimeMinimum(range.duration, duration)), of: mixedTrack, at: range.start)
        }
        guard let session = AVAssetExportSession(asset: final, presetName: AVAssetExportPresetPassthrough) else {
            throw CoreError(tr("Couldn't create the export session.", "내보내기 세션을 만들 수 없습니다."))
        }
        session.outputURL = destination
        session.outputFileType = container.fileType
        session.shouldOptimizeForNetworkUse = false
        if container == .mov { session.metadata = try await src.load(.metadata) }
        try await CutExporter.runExport(session, to: destination, as: container.fileType, progress: { progress(0.5 + 0.5 * $0) })
        notes.append(String(format: tr("Sound mixed in: %d layer(s); the picture is unchanged.", "소리 섞기: %d개 레이어. 영상은 그대로입니다."), layers.count))
        // The mix replaces the file's sound with one track. Extra sound tracks (an iPhone's spatial audio) would play
        // without the music, so they are left out, and the report says so instead of dropping them silently.
        let extra = try await src.loadTracks(withMediaType: .audio).count - 1
        if extra > 0 {
            notes.append(String(format: tr("%d extra sound track(s), such as spatial audio, were left out: they can't carry the added sound.",
                                           "추가 오디오 트랙 %d개(공간 오디오 등)는 더한 소리를 담을 수 없어 뺐습니다."), extra))
        }
        return MixResult(mixed: true, notes: notes, layers: layers.count)
    }

    /// Checks `mixed` against `original`: the picture identical frame for frame (data and display time), the length the same, and the
    /// sound equal to the original's sound plus every layer (decoded independently here, at its volume and fades).
    public static func verify(
        original: URL, mixed: URL, audio: [AudioSegment], provider: SourceAssetProvider = FileSourceProvider()
    ) async throws -> Report {
        var details: [String] = [], failures: [String] = []
        let a = AVURLAsset(url: original), b = AVURLAsset(url: mixed)
        let assets = SourceAssets(provider: provider)
        let durationA = try await a.load(.duration), durationB = try await b.load(.duration)
        if abs(CMTimeSubtract(durationA, durationB).seconds) > 0.01 { failures.append(String(format: tr("length changed from %.3f s to %.3f s", "길이가 %.3f초에서 %.3f초로 바뀜"), durationA.seconds, durationB.seconds)) }

        // picture
        if let va = try await a.loadTracks(withMediaType: .video).first, let vb = try await b.loadTracks(withMediaType: .video).first {
            let whole = CMTimeRange(start: .zero, duration: durationA)
            let ra = try await CutVerifier.videoFrames(asset: a, track: va, range: whole, origin: .zero, mapping: try await va.load(.segments))
            let rb = try await CutVerifier.videoFrames(asset: b, track: vb, range: whole, origin: .zero, mapping: try await vb.load(.segments))
            if let problem = CutVerifier.compareVideo(ra, rb, tolerance: 1.0 / 600) { failures.append(tr("picture: \(problem)", "영상: \(problem)")) }
            else { details.append(tr("picture: \(ra.shown.count) frames identical in data and display time", "영상: \(ra.shown.count)프레임이 데이터와 표시 시각까지 동일")) }
        } else { failures.append(tr("picture: no video track", "영상 트랙 없음")) }

        // sound: expected = the file's own sound + each layer, decoded independently and summed
        let baseTrack = try await Renderer.decodableAudioTrack(in: try await a.loadTracks(withMediaType: .audio))
        let outTrack = try await Renderer.decodableAudioTrack(in: try await b.loadTracks(withMediaType: .audio))
        guard let outTrack else { failures.append(tr("sound: the mixed file has no sound", "소리: 섞은 파일에 소리가 없음")); return Report(ok: false, details: details, failures: failures) }
        let rate = 48_000.0
        let settings = CutVerifier.pcmSettings(sampleRate: rate, channels: 2)
        let total = Int(durationA.seconds * rate)
        /// The sound of `track` over `range` as a full-length stereo array, placed at `start`, with its volume and fades applied.
        func layerSamples(_ track: AVAssetTrack, asset: AVAsset, range: CMTimeRange, at start: CMTime, volume: Double, fadeIn: Double, fadeOut: Double) -> [Float] {
            var result = [Float](repeating: 0, count: total * 2)
            guard let stream = CutVerifier.PCMStream(asset: asset, track: track, range: range, settings: settings) else { return result }
            let first = Int((start.seconds * rate).rounded())
            let samples = stream.take(Int(range.duration.seconds * rate) * 2 + 4096)
            let frames = samples.count / 2
            for i in 0..<frames {
                let index = first + i
                guard index >= 0, index < total else { continue }
                let t = Double(i) / rate, length = Double(frames) / rate
                var g = volume
                if fadeIn > 0, t < fadeIn { g *= t / fadeIn }
                if fadeOut > 0, t > length - fadeOut { g *= max((length - t) / fadeOut, 0) }
                result[2 * index] = Float(g) * samples[2 * i]
                result[2 * index + 1] = Float(g) * samples[2 * i + 1]
            }
            return result
        }
        var base = [Float](repeating: 0, count: total * 2)
        if let baseTrack { base = layerSamples(baseTrack, asset: a, range: CMTimeRange(start: .zero, duration: durationA), at: .zero, volume: 1, fadeIn: 0, fadeOut: 0) }
        var layers: [(samples: [Float], name: String, window: (Int, Int))] = []
        for segment in audio {
            let asset = try await assets.asset(for: segment.source)
            guard let track = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) else { continue }
            var range = segment.range
            if let sound = try await FrameGrid.soundRange(of: asset) { range = range.intersection(sound) }
            guard !range.isEmpty else { continue }
            let at = CMTimeAdd(segment.outputStart.cmTime, CMTimeSubtract(range.start, segment.start.cmTime))
            layers.append((layerSamples(track, asset: asset, range: range, at: at, volume: segment.volume, fadeIn: segment.fadeIn, fadeOut: segment.fadeOut),
                           segment.source.displayName, (Int(at.seconds * rate), Int((at.seconds + range.duration.seconds) * rate))))
        }
        guard let stream = CutVerifier.PCMStream(asset: b, track: outTrack, range: CMTimeRange(start: .zero, duration: durationB), settings: settings) else {
            failures.append(tr("sound: can't decode the mixed file", "소리: 섞은 파일을 디코딩할 수 없음")); return Report(ok: false, details: details, failures: failures)
        }
        let actual = stream.take(total * 2 + 8192)
        let second = Int(rate) * 2
        let maxShift = Int(rate * 0.008)          // 8 ms (a quarter of a video frame): AVFoundation's mixer places a layer within a few ms of the plan (packet boundaries, 1/600 s storage, resampling); far below what can be heard

        // Each layer's own placement: the shift (within 8 ms) at which it fits the mix best, found at its loudest
        // second with the file's own sound and the other layers taken out. The layer goes into the expected mix as it really sits.
        var current = base
        for layer in layers { for i in current.indices { current[i] += layer.samples[i] } }
        var lags = [Int](repeating: 0, count: layers.count)
        for (n, layer) in layers.enumerated() {
            var others = current
            for i in others.indices { others[i] -= layer.samples[i - 2 * lags[n] >= 0 && i - 2 * lags[n] < layer.samples.count ? i - 2 * lags[n] : i] * (i - 2 * lags[n] >= 0 && i - 2 * lags[n] < layer.samples.count ? 1 : 0) }
            var loudest = (energy: 0.0, start: layer.window.0 * 2)
            var s0 = max(layer.window.0, 0) * 2
            while s0 + second <= min(layer.window.1 * 2, layer.samples.count) {
                var e = 0.0
                for i in s0..<(s0 + second) { e += Double(layer.samples[i] * layer.samples[i]) }
                if e > loudest.energy { loudest = (e, s0) }
                s0 += second
            }
            var lag = 0
            if loudest.energy > 1e-3 {
                func error(_ shift: Int) -> Double {
                    var d = 0.0
                    for i in stride(from: loudest.start + 400, to: min(loudest.start + second - 400, actual.count - 400), by: 2) {
                        let j = i - 2 * shift
                        let layerValue = j >= 0 && j < layer.samples.count ? layer.samples[j] : 0
                        let diff = Double(actual[i] - others[i] - layerValue); d += diff * diff
                    }
                    return d
                }
                var best = error(0)
                for shift in -maxShift - 40...maxShift + 40 where shift != 0 { let e = error(shift); if e < best { best = e; lag = shift } }
                if abs(lag) > maxShift { failures.append(tr("sound: \(layer.name) is shifted by \(lag) samples", "소리: \(layer.name)이(가) \(lag)샘플 밀림")) }
                else if lag != 0 { details.append(String(format: tr("sound: %@ sits %.2f ms off the plan (1/600 s storage and resampling)", "소리: %@ 위치가 계획과 %.2fms 차이 (1/600초 저장과 리샘플링)"), layer.name, Double(lag) / rate * 1000)) }
            }
            lags[n] = lag
            for i in others.indices {
                let j = i - 2 * lag
                if j >= 0, j < layer.samples.count { others[i] += layer.samples[j] }
            }
            current = others
        }
        let expected0 = current
        // the encoder clips at full scale: a mix that is louder than that is compared as it will actually sound
        var expected = expected0
        var peak: Float = 0
        for i in expected.indices { peak = max(peak, abs(expected[i])); expected[i] = min(max(expected[i], -1), 1) }
        if peak > 1 { details.append(String(format: tr("sound: the mix peaks at %.1f dB over full scale and is clipped (turn a layer down)", "소리: 섞은 소리가 최대 %.1f dB 만큼 한계를 넘어 잘립니다 (레이어 볼륨을 낮춰 보세요)"), 20 * log10(Double(peak)))) }

        // error energy against the expected mix, per second so a local fault is not averaged away
        var worst = 0.0, worstAt = 0
        var start = 0
        while start + second <= min(expected.count, actual.count) {
            var e = 0.0, d = 0.0
            for i in start..<(start + second) { e += Double(expected[i] * expected[i]); let diff = Double(actual[i] - expected[i]); d += diff * diff }
            // a second quieter than -40 dBFS is judged against that floor: the encoder's own noise would swamp a ratio of tiny numbers
            let floorEnergy = 1e-4 * Double(second)
            if e / Double(second) > 1e-6 {
                let ratio = (d / max(e, floorEnergy)).squareRoot()
                if ratio > worst { worst = ratio; worstAt = start / second }
            }
            start += second
        }
        if worst > 0.35 { failures.append(String(format: tr("sound: differs from the expected mix by %.0f%% (energy) around %d s", "소리: 기대한 섞임과 %.0f%% 달라짐 (약 %d초 부근)"), worst * 100, worstAt)) }
        else { details.append(String(format: tr("sound: matches the expected mix (worst second %.1f%% off; AAC adds a few percent)", "소리: 기대한 섞임과 일치 (가장 어긋난 1초 %.1f%%, AAC 오차 포함)"), worst * 100)) }
        return Report(ok: failures.isEmpty, details: details, failures: failures)
    }
}
