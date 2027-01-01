import AVFoundation
import BokkiEncoderCore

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
        guard exported.standardizedFileURL != destination.standardizedFileURL else {
            throw CoreError(tr("The mixed file can't replace the export it is made from.", "섞은 파일로 원본 내보내기를 덮어쓸 수 없습니다."))
        }
        try CutExporter.requireNewOutput(destination)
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

        // the sound format: the file's own when it has sound (so the output keeps one format), else the first layer's
        let formatSource = baseAudio ?? layers[0].track
        var (pcm, write) = try await Renderer.audioSettings(for: formatSource)
        // always stereo: layers are usually stereo, and a mono file mixed down to mono would no longer be the sum the verification expects
        pcm[AVNumberOfChannelsKey] = 2
        write[AVNumberOfChannelsKey] = 2
        let mixRate = pcm[AVSampleRateKey] as? Double ?? 48_000
        if write[AVFormatIDKey] as? UInt32 == kAudioFormatMPEG4AAC {
            // at least 128 kb/s for the stereo mix, inside what AAC takes at this rate (an 8 kHz video's mix failed)
            write[AVEncoderBitRateKey] = Renderer.encodableAACBitrate(max(write[AVEncoderBitRateKey] as? Int ?? 0, 128_000), sampleRate: mixRate, channels: 2)
        }
        var converted: [URL] = []
        var convertedAssets: [AVURLAsset] = []    // held until the mix is read: a composition does not keep its sources alive
        defer { for url in converted { try? FileManager.default.removeItem(at: url) } }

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
            // A layer at another sample rate is converted here first, the way the check reads it: the audio mix's own rate
            // conversion placed a 44.1 kHz layer 3.75 ms early on a 48 kHz file and 12.7 ms late on a 32 kHz one (2026-11-29).
            if try await sampleRate(of: layer.track) != mixRate {
                let caf = try await convert(asset: layer.asset, track: layer.track, range: CMTimeRange(start: range.start, duration: length), rate: mixRate)
                converted.append(caf)
                let pcmAsset = AVURLAsset(url: caf)
                convertedAssets.append(pcmAsset)
                guard let pcmTrack = try await pcmAsset.loadTracks(withMediaType: .audio).first else { continue }
                let pcmRange = try await pcmTrack.load(.timeRange)
                try track.insertTimeRange(CMTimeRange(start: pcmRange.start, duration: CMTimeMinimum(length, pcmRange.duration)), of: pcmTrack, at: placed)
            } else {
                try track.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: layer.track, at: placed)
            }
            let p = AVMutableAudioMixInputParameters(track: track)
            let gain = Float(layer.segment.volume)
            let points = layer.segment.speechEnvelope ?? FadeEnvelope.points(fadeIn: layer.segment.fadeIn, fadeOut: layer.segment.fadeOut, duration: length.seconds)
            FadeEnvelope.apply(points, volume: gain, to: p, at: placed, length: length.seconds)
            tracks.append(track)
            parameters.append(p)
        }
        guard !tracks.isEmpty else { throw CoreError(tr("Nothing to mix.", "섞을 소리가 없습니다.")) }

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
        try Renderer.stopIfCancelled(reader: reader, writer: writer, url: mixed)
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CoreError(tr("Couldn't read the sound.", "소리를 읽지 못했습니다.")) }
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Mixing the sound failed.", "소리 섞기에 실패했습니다.")) }
        withExtendedLifetime(convertedAssets) {}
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
        session.shouldOptimizeForNetworkUse = false
        let movieTags = container == .mov ? try await src.load(.metadata) : []
        if container == .mov { session.metadata = movieTags }
        try await CutExporter.runExport(session, to: destination, as: container.fileType, progress: { progress(0.5 + 0.5 * $0) })
        do {
            if container == .mov { try await BokkiCapture.verifyMovieMetadata(movieTags, in: AVURLAsset(url: destination)) }
        }
        catch { try? FileManager.default.removeItem(at: destination); throw error }   // no half-written file left as the result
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

    /// The sample rate of a sound track (0 when it can't be read).
    static func sampleRate(of track: AVAssetTrack) async throws -> Double {
        guard let format = try await track.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return 0 }
        return asbd.mSampleRate
    }

    /// `range` of the track decoded to stereo float at `rate`, as a temporary CAF file that starts at 0. It is read the way
    /// `verify` reads a layer, so the mix and the check place it alike.
    static func convert(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, rate: Double) async throws -> URL {
        let settings = CutVerifier.pcmSettings(sampleRate: rate, channels: 2)
        guard let stream = CutVerifier.PCMStream(asset: asset, track: track, range: range, settings: settings),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true) else {
            throw CoreError(tr("Couldn't read the sound.", "소리를 읽지 못했습니다."))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-layer-\(UUID().uuidString).caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: true)
        let frames = Int(rate)              // a second at a time
        while true {
            try Task.checkCancellation()
            let samples = stream.take(frames * 2)
            guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count / 2)) else { break }
            buffer.frameLength = AVAudioFrameCount(samples.count / 2)
            samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
            }
            try file.write(from: buffer)
            if samples.count < frames * 2 { break }
        }
        file.close()                        // the header is finished only here; read before it, the file is unusable
        return url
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
            let ra = try await CutVerifier.videoFrames(asset: a, track: va, range: whole, origin: .zero, mapping: MediaEditIndex(segments: try await va.load(.segments)))
            let rb = try await CutVerifier.videoFrames(asset: b, track: vb, range: whole, origin: .zero, mapping: MediaEditIndex(segments: try await vb.load(.segments)))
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
        let frames = Int(rate)              // one second, in frames
        let second = frames * 2             // one second, in interleaved samples
        let seconds = total / frames        // the whole seconds that are compared
        let maxShift = Int(rate * 0.008)          // 8 ms (a quarter of a video frame): AVFoundation's mixer places a layer within a few ms of the plan (packet boundaries, 1/600 s storage, resampling); far below what can be heard

        // Every sound is read one second at a time, in order, three times (loudest second, placement, comparison), and none is
        // held at full length: the file's sound, the mix and every layer each used to be a full-length array (a 10-minute film
        // with one music layer held about 1.5 GB of samples, more than an iPhone gives an app).
        struct Sound { var asset: AVAsset; var track: AVAssetTrack; var range: CMTimeRange; var first: Int; var limit: Int; var volume: Double; var fadeIn: Double; var fadeOut: Double; var length: Double; var envelope: [FadePoint]? = nil }
        var sounds: [(sound: Sound, name: String)] = []
        for segment in audio {
            let asset = try await assets.asset(for: segment.source)
            guard let track = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) else { continue }
            var range = segment.range
            if let sound = try await FrameGrid.soundRange(of: asset) { range = range.intersection(sound) }
            guard !range.isEmpty else { continue }
            let at = CMTimeAdd(segment.outputStart.cmTime, CMTimeSubtract(range.start, segment.start.cmTime))
            // the fade out ends where the mix ends the layer: at the end of its sound, or at the end of the file when it runs past it
            let length = min(range.duration.seconds, durationA.seconds - at.seconds)
            sounds.append((Sound(asset: asset, track: track, range: range, first: Int((at.seconds * rate).rounded()), limit: min(Int(range.duration.seconds * rate) + 2048, total - Int((at.seconds * rate).rounded())),
                                 volume: segment.volume, fadeIn: segment.fadeIn, fadeOut: segment.fadeOut, length: length, envelope: segment.speechEnvelope), segment.source.displayName))
        }
        let baseSound = baseTrack.map { Sound(asset: a, track: $0, range: CMTimeRange(start: .zero, duration: durationA), first: 0, limit: total, volume: 1, fadeIn: 0, fadeOut: 0, length: durationA.seconds) }
        guard CutVerifier.PCMStream(asset: b, track: outTrack, range: CMTimeRange(start: .zero, duration: durationB), settings: settings) != nil else {
            failures.append(tr("sound: can't decode the mixed file", "소리: 섞은 파일을 디코딩할 수 없음")); return Report(ok: false, details: details, failures: failures)
        }
        let actualSound = Sound(asset: b, track: outTrack, range: CMTimeRange(start: .zero, duration: durationB), first: 0, limit: total + 4096, volume: 1, fadeIn: 0, fadeOut: 0, length: 0)
        func lane(_ sound: Sound?) -> MixLane { MixLane(sound.flatMap { CutVerifier.PCMStream(asset: $0.asset, track: $0.track, range: $0.range, settings: settings) },
                                                       first: sound?.first ?? 0, limit: sound?.limit ?? 0, volume: sound?.volume ?? 1, fadeIn: sound?.fadeIn ?? 0,
                                                       fadeOut: sound?.fadeOut ?? 0, length: sound?.length ?? 0, envelope: sound?.envelope, rate: rate, frames: frames) }

        // 1. each layer's loudest whole second, on its own
        var loudest = [Int?](repeating: nil, count: sounds.count)
        for (n, entry) in sounds.enumerated() {
            let layer = lane(entry.sound)
            let firstSecond = max(entry.sound.first, 0) / frames
            var best = 0.0
            // a second that holds part of the layer counts: a sound effect is shorter than a second, and one that never got its
            // placement fitted failed the check over a 3.75 ms offset the music beside it was allowed (2026-11-29)
            let windowEnd = Int(((Double(entry.sound.first) / rate) + entry.sound.range.duration.seconds) * rate)
            var k = firstSecond
            while k < seconds, k * frames < windowEnd, (k + 1) * frames <= total {
                let chunk = layer.chunk(k)
                var e = 0.0
                for v in chunk { e += Double(v * v) }
                if e > best { best = e; loudest[n] = k }
                k += 1
            }
            if best <= 1e-3 { loudest[n] = nil }
        }

        /// The layers' values around second p: index j counts from the start of second p (negative is the second before).
        func value(_ prev: [Float], _ cur: [Float], _ next: [Float], _ j: Int) -> Float {
            j < 0 ? (j >= -second ? prev[second + j] : 0) : j < second ? cur[j] : (j - second < second ? next[j - second] : 0)
        }

        // 2. each layer's own placement: the shift (within 8 ms) at which it fits the mix best, found at its loudest second with
        // the file's own sound and the other layers taken out. The layer goes into the expected mix as it really sits.
        var lags = [Int](repeating: 0, count: sounds.count)
        if let last = loudest.compactMap({ $0 }).max() {
            let base = lane(baseSound), actual = lane(actualSound), layers = sounds.map { lane($0.sound) }
            let zeros = [Float](repeating: 0, count: second)
            var prev = [[Float]](repeating: zeros, count: sounds.count), cur = prev
            var curBase = zeros, curActual = zeros
            for k in 0...(last + 1) {
                let next = layers.map { $0.chunk(k) }
                let nextBase = base.chunk(k), nextActual = actual.chunk(k)
                let p = k - 1
                for n in sounds.indices where p >= 0 && loudest[n] == p {
                    var others = curBase
                    for m in sounds.indices where m != n { for i in 0..<second { others[i] += cur[m][i] } }
                    func error(_ shift: Int) -> Double {
                        var d = 0.0
                        for i in stride(from: 400, to: second - 400, by: 2) {
                            let diff = Double(curActual[i] - others[i] - value(prev[n], cur[n], next[n], i - 2 * shift)); d += diff * diff
                        }
                        return d
                    }
                    var lag = 0
                    var best = error(0)
                    for shift in -maxShift - 40...maxShift + 40 where shift != 0 { let e = error(shift); if e < best { best = e; lag = shift } }
                    let name = sounds[n].name
                    if abs(lag) > maxShift { failures.append(tr("sound: \(name) is shifted by \(lag) samples", "소리: \(name)이(가) \(lag)샘플 밀림")) }
                    else if lag != 0 { details.append(String(format: tr("sound: %@ sits %.2f ms off the plan (1/600 s storage and resampling)", "소리: %@ 위치가 계획과 %.2fms 차이 (1/600초 저장과 리샘플링)"), name, Double(lag) / rate * 1000)) }
                    lags[n] = lag
                }
                prev = cur; cur = next; curBase = nextBase; curActual = nextActual
            }
        }

        // 3. error energy against the expected mix, per second so a local fault is not averaged away. The encoder clips at full
        // scale: a mix that is louder than that is compared as it will actually sound.
        var worst = 0.0, worstAt = 0
        var peak: Float = 0
        do {
            let base = lane(baseSound), actual = lane(actualSound), layers = sounds.map { lane($0.sound) }
            let zeros = [Float](repeating: 0, count: second)
            var prev = [[Float]](repeating: zeros, count: sounds.count), cur = prev
            var curBase = zeros, curActual = zeros
            var k = 0
            while k <= seconds {
                let next = layers.map { $0.chunk(k) }
                let nextBase = base.chunk(k), nextActual = actual.chunk(k)
                let p = k - 1
                if p >= 0 {
                    var expected = curBase
                    for n in sounds.indices { for i in 0..<second { expected[i] += value(prev[n], cur[n], next[n], i - 2 * lags[n]) } }
                    var e = 0.0, d = 0.0
                    for i in 0..<second {
                        peak = max(peak, abs(expected[i]))
                        let x = min(max(expected[i], -1), 1)
                        e += Double(x * x); let diff = Double(curActual[i] - x); d += diff * diff
                    }
                    // a second quieter than -40 dBFS is judged against that floor: the encoder's own noise would swamp a ratio of tiny numbers
                    let floorEnergy = 1e-4 * Double(second)
                    if e / Double(second) > 1e-6 {
                        let ratio = (d / max(e, floorEnergy)).squareRoot()
                        if ratio > worst { worst = ratio; worstAt = p }
                    }
                }
                prev = cur; cur = next; curBase = nextBase; curActual = nextActual
                k += 1
            }
        }
        if peak > 1 { details.append(String(format: tr("sound: the mix peaks at %.1f dB over full scale and is clipped (turn a layer down)", "소리: 섞은 소리가 최대 %.1f dB 만큼 한계를 넘어 잘립니다 (레이어 볼륨을 낮춰 보세요)"), 20 * log10(Double(peak)))) }
        if worst > 0.35 { failures.append(String(format: tr("sound: differs from the expected mix by %.0f%% (energy) around %d s", "소리: 기대한 섞임과 %.0f%% 달라짐 (약 %d초 부근)"), worst * 100, worstAt)) }
        else { details.append(String(format: tr("sound: matches the expected mix (worst second %.1f%% off; AAC adds a few percent)", "소리: 기대한 섞임과 일치 (가장 어긋난 1초 %.1f%%, AAC 오차 포함)"), worst * 100)) }
        return Report(ok: failures.isEmpty, details: details, failures: failures)
    }
}

/// One sound of the mix check, read one second at a time and in order: chunk k is output frames k·n ..< (k+1)·n as interleaved
/// stereo, at the sound's volume and fades, zeros where it is silent.
final class MixLane {
    private let stream: CutVerifier.PCMStream?
    private let first: Int, limit: Int, frames: Int
    private let envelope: [FadePoint]?
    private var corner = 0
    private let volume: Double, fadeIn: Double, fadeOut: Double, length: Double, rate: Double
    private var read = 0            // frames of the sound taken so far
    private var ended = false

    init(_ stream: CutVerifier.PCMStream?, first: Int, limit: Int, volume: Double, fadeIn: Double, fadeOut: Double, length: Double, envelope: [FadePoint]? = nil, rate: Double, frames: Int) {
        self.envelope = envelope
        self.stream = stream; self.first = first; self.limit = limit; self.volume = volume
        self.fadeIn = fadeIn; self.fadeOut = fadeOut; self.length = length; self.rate = rate; self.frames = frames
    }

    /// Output second `k`. Called with rising `k` (seconds may be skipped; the sound is then read past them).
    func chunk(_ k: Int) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        let start = k * frames
        let from = max(start, first), to = min(start + frames, first + limit)
        guard to > from, let stream, !ended else { return out }
        let skip = (from - first) - read
        if skip > 0 { let skipped = stream.take(skip * 2).count / 2; read += skipped; if skipped < skip { ended = true; return out } }
        let samples = stream.take((to - from) * 2)
        if samples.count < (to - from) * 2 { ended = true }
        for f in 0..<(samples.count / 2) {
            let t = Double(read + f) / rate
            var g = volume
            if let envelope, envelope.count >= 2 {
                while corner + 2 < envelope.count && t >= envelope[corner + 1].time { corner += 1 }
                let a = envelope[corner], b = envelope[corner + 1]
                let fraction = min(1, max(0, (t - a.time) / max(1e-9, b.time - a.time)))
                g *= a.gain + (b.gain - a.gain) * fraction
            } else {
                if fadeIn > 0, t < fadeIn { g *= t / fadeIn }
                if fadeOut > 0, t > length - fadeOut { g *= max((length - t) / fadeOut, 0) }
            }
            let o = (from - start + f) * 2
            out[o] = Float(g) * samples[2 * f]
            out[o + 1] = Float(g) * samples[2 * f + 1]
        }
        read += samples.count / 2
        return out
    }
}
