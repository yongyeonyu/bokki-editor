import AVFoundation

/// Makes the clip a timelapse cut plays: one picture of the footage every `Timelapse.interval`, stamped `1/fps` apart, plus
/// silence where the footage had sound. Two ways, chosen per cut:
///
/// - **lossless**: when a clean key frame (`FrameGrid.cleanSyncTimes`) sits near every wanted time (within a quarter of the
///   interval), those key frames are copied as they are and only their times change. Only those samples are read, so an
///   hour of footage takes seconds. The result is in the footage's own format and joins the other cuts as a copy.
/// - **re-encoded**: otherwise the first frame at or after each wanted time is decoded (the reader starts at the key frame
///   before it, never at the start of the file) and encoded in the footage's codec, size and colour.
///
/// Results are kept in `cacheDirectory` under a name made of the footage, the range and the settings, so the preview and
/// every later export of the same cut reuse one file.
public enum TimelapseBaker {
    public struct Result: Sendable {
        public var url: URL
        public var frames: Int
        public var lossless: Bool
    }

    /// Where made timelapses are kept (removed with `clearCache`, and by iOS when space runs low).
    public static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BOKKI-timelapse", isDirectory: true)
    }

    public static func clearCache() { try? FileManager.default.removeItem(at: cacheDirectory) }

    /// The cache file for `source` over `range` with `timelapse`.
    public static func cacheURL(source: SourceRef, range: CMTimeRange, timelapse: Timelapse) -> URL {
        func t(_ x: CMTime) -> String { "\(x.value)/\(x.timescale)" }
        let key = "\(source.id)|\(t(range.start))|\(t(range.end))|\(timelapse.interval.value)|\(timelapse.fps)|v2"   // v2: silence ends on the last picture's sample (2026-11-28)
        // FNV-1a: stable across launches (Swift's `hashValue` is not)
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return cacheDirectory.appendingPathComponent(String(format: "tl-%016llx.mov", hash))
    }

    /// The key frames a lossless timelapse would copy, one per picture, or nil when some picture has no key frame close
    /// enough (then the timelapse is re-encoded).
    public static func losslessPicks(grid: FrameGrid, range: CMTimeRange, timelapse: Timelapse) -> [CMTime]? {
        let keys = grid.cleanSyncTimes
        guard !keys.isEmpty else { return nil }
        let tolerance = timelapse.interval.seconds / 4
        var picks: [CMTime] = []
        var lower = 0
        for offset in timelapse.sampleOffsets(sourceDuration: range.duration) {
            let wanted = CMTimeAdd(range.start, offset)
            // the first key frame at or after `wanted`, then the nearer of it and the one before
            while lower < keys.count, CMTimeCompare(keys[lower], wanted) < 0 { lower += 1 }
            var best: CMTime?
            for i in [lower - 1, lower] where keys.indices.contains(i) {
                let k = keys[i]
                guard range.containsTime(k), abs(CMTimeSubtract(k, wanted).seconds) <= tolerance + 1e-6 else { continue }
                if best == nil || abs(CMTimeSubtract(k, wanted).seconds) < abs(CMTimeSubtract(best!, wanted).seconds) { best = k }
            }
            guard let best, picks.last.map({ CMTimeCompare(best, $0) > 0 }) ?? true else { return nil }
            picks.append(best)
        }
        return picks
    }

    /// Makes (or finds in the cache) the timelapse of `range` of `asset`.
    public static func bake(asset: AVAsset, source: SourceRef, range: CMTimeRange, timelapse: Timelapse, grid given: FrameGrid? = nil,
                            progress: (@Sendable (Double) -> Void)? = nil) async throws -> Result {
        let url = cacheURL(source: source, range: range, timelapse: timelapse)
        let frames = timelapse.frameCount(sourceDuration: range.duration)
        let grid: FrameGrid
        if let given { grid = given } else { grid = try await FrameGrid.load(asset, name: source.displayName) }
        let picks = losslessPicks(grid: grid, range: range, timelapse: timelapse)
        if FileManager.default.fileExists(atPath: url.path) { return Result(url: url, frames: frames, lossless: picks != nil) }
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let temp = cacheDirectory.appendingPathComponent("making-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        let times: [CMTime]
        if let picks { times = picks }
        else {
            // the first frame at or after each wanted time (two wanted times never share one: the interval is at least half a second)
            times = timelapse.sampleOffsets(sourceDuration: range.duration).map { grid.ceil(CMTimeAdd(range.start, $0)) }
        }
        let written = try await write(asset: asset, times: times, copy: picks != nil, fps: timelapse.fps, to: temp, progress: progress)
        guard written == frames else {
            throw CoreError(tr("The timelapse came out with \(written) pictures instead of \(frames).", "타임랩스가 \(frames)장이 아니라 \(written)장으로 만들어졌습니다."))
        }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
        return Result(url: url, frames: frames, lossless: picks != nil)
    }

    /// `plan` with every timelapse segment replaced by its made clip (an ordinary segment of that file, silent).
    public static func substitute(_ plan: EditPlan, provider: SourceAssetProvider = FileSourceProvider()) async throws -> EditPlan {
        guard plan.segments.contains(where: { $0.timelapse != nil }) else { return plan }
        var result = plan
        for i in result.segments.indices {
            let segment = result.segments[i]
            guard let timelapse = segment.timelapse else { continue }
            try Task.checkCancellation()
            let asset = try await provider.asset(for: segment.source)
            let made = try await bake(asset: asset, source: segment.source, range: segment.range, timelapse: timelapse)
            var ref = SourceRef(url: made.url)
            ref.fill = segment.source.fill
            ref.adjust = segment.source.adjust
            var replaced = CutSegment(source: ref, start: RationalTime(.zero), end: RationalTime(timelapse.timelineDuration(sourceDuration: segment.sourceDuration)))
            replaced.transitionOut = nil
            result.segments[i] = replaced
        }
        return result
    }

    // MARK: - Writing

    /// Writes one picture per time in `times` (movie times of `asset`), `1/fps` apart from zero, and silence as long as
    /// the pictures where the footage has sound. `copy`: the times are key frames and their samples are copied unchanged.
    static func write(asset: AVAsset, times: [CMTime], copy: Bool, fps: Int, to url: URL, progress: (@Sendable (Double) -> Void)?) async throws -> Int {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("No video track to make the timelapse from.", "타임랩스를 만들 영상 트랙이 없습니다."))
        }
        let trackRange = try await video.load(.timeRange)
        let transform = try await video.load(.preferredTransform)
        // the footage on a composition from movie time zero: its samples carry movie times, the times `FrameGrid` lists
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CoreError(tr("Couldn't prepare the timelapse.", "타임랩스를 준비하지 못했습니다."))
        }
        try track.insertTimeRange(CMTimeRange(start: .zero, end: trackRange.end), of: video, at: .zero)

        let config = copy ? nil : try await VideoEncoderConfig.make(for: video, format: format, bitrateScale: Reencoder.bitrateLadder[0], sourceFrameCount: times.count)
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: config.map { [kCVPixelBufferPixelFormatTypeKey as String: $0.pixelFormat] })
        output.alwaysCopiesSampleData = false
        output.supportsRandomAccess = true
        reader.add(output)
        // a sliver from each time: the reader starts at the key frame before it and hands out what lies in the sliver
        let sliver = CMTime(value: 1, timescale: 1200)
        let ranges = times.map { CMTimeRange(start: $0, duration: sliver) }
        guard let first = ranges.first else { return 0 }
        reader.timeRange = first

        let timescale: CMTimeScale = 600 % fps == 0 ? 600 : CMTimeScale(fps * 100)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieTimeScale = timescale
        let input: AVAssetWriterInput
        if let config {
            input = config.makeInput(timescale: timescale)
        } else {
            input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
            input.transform = transform
            input.expectsMediaDataInRealTime = false
            input.mediaTimeScale = timescale
        }
        writer.add(input)
        let total = CMTime(value: CMTimeValue(times.count), timescale: CMTimeScale(fps))
        // silence in the footage's sound format, so the made clip joins cuts with sound as a copy
        var sound: (input: AVAssetWriterInput, format: CMAudioFormatDescription)?
        if let audio = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) {
            let write = try await Renderer.audioSettings(for: audio).1
            let rate = (write[AVSampleRateKey] as? Double) ?? 48_000, channels = (write[AVNumberOfChannelsKey] as? Int) ?? 2
            var asbd = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                   mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
                                                   mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
            var pcm: CMAudioFormatDescription?
            if CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &pcm) == noErr, let pcm {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
                a.expectsMediaDataInRealTime = false
                writer.add(a)
                sound = (a, pcm)
            }
        }

        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the footage.", "영상을 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start the timelapse.", "타임랩스를 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        var failed = false
        defer { if failed || writer.status != .completed { writer.cancelWriting() } }

        func waitUntilReady(_ input: AVAssetWriterInput) async throws {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }

        // silence goes in alongside the pictures: the writer interleaves the tracks, and pictures held back waiting for sound
        // would keep the decoder's buffers, so the reader would stop handing out more
        var soundAt = CMTime.zero
        func feedSound(until end: CMTime) async throws {
            guard let sound else { return }
            while CMTimeCompare(soundAt, end) < 0 {
                let to = CMTimeMinimum(CMTimeAdd(soundAt, CMTime(value: 1, timescale: 10)), end)
                guard let quiet = Renderer.silence(from: soundAt, to: to, format: sound.format) else { soundAt = end; return }
                try await waitUntilReady(sound.input)
                guard sound.input.append(quiet) else { throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
                soundAt = to
            }
        }

        var written = 0
        var next = 0                       // the time being looked for
        var reset = false
        var sliverIndex = 1                // the next sliver to ask the reader for
        while next < times.count {
            try Task.checkCancellation()
            guard let sample = output.copyNextSampleBuffer() else {
                if reader.status == .failed { failed = true; throw reader.error ?? CoreError(tr("Couldn't read the footage.", "영상을 읽지 못했습니다.")) }
                // one sliver at a time: given several at once, a decoding output stops after the first and never returns
                guard sliverIndex < ranges.count else { break }
                while sliverIndex < ranges.count, sliverIndex < next { sliverIndex += 1 }
                guard sliverIndex < ranges.count else { break }
                reset = true
                output.reset(forReadingTimeRanges: [NSValue(timeRange: ranges[sliverIndex])])
                sliverIndex += 1
                continue
            }
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            // a reset reader stamps its samples with a new epoch, and CMTimeCompare orders epochs before values
            var pts = CMSampleBufferGetPresentationTimeStamp(sample)
            pts.epoch = 0
            // skip what the reader hands out before the wanted time (a decoder's lead-in, a sample decoded before it)
            while next < times.count, CMTimeCompare(pts, CMTimeAdd(times[next], sliver)) >= 0 { next += 1 }   // a missed time: counted short below
            guard next < times.count, abs(CMTimeSubtract(pts, times[next]).seconds) < 0.0005 else { continue }
            if copy {
                let attachments = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
                guard !(attachments?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false) else { continue }
            }
            let at = CMTime(value: CMTimeValue(written), timescale: CMTimeScale(fps))
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(fps)), presentationTimeStamp: at, decodeTimeStamp: copy ? at : .invalid)
            var stamped: CMSampleBuffer?
            guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &stamped) == noErr,
                  let stamped else { continue }
            try await feedSound(until: CMTimeMinimum(CMTimeAdd(at, CMTime(value: 1, timescale: CMTimeScale(fps))), total))
            try await waitUntilReady(input)
            guard input.append(stamped) else { failed = true; input.markAsFinished(); throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
            written += 1
            next += 1
            progress?(Double(written) / Double(times.count))
        }
        if reset { output.markConfigurationAsFinal() }
        input.markAsFinished()
        if let sound {
            try await feedSound(until: total)
            sound.input.markAsFinished()
        }
        reader.cancelReading()
        // with sound, the session ends on the sample the last picture ends in (rounded up): 10 pictures at 30 fps are 10,666⅔
        // samples at 32 kHz, and silence cut to 10,666 left a gap under a tick that pulled the next cut's sound a tick early
        var sessionEnd = total
        if let rate = sound.flatMap({ CMAudioFormatDescriptionGetStreamBasicDescription($0.format)?.pointee.mSampleRate }), rate > 0 {
            sessionEnd = CMTimeMaximum(total, CMTimeConvertScale(total, timescale: CMTimeScale(rate), method: .roundTowardPositiveInfinity))
        }
        writer.endSession(atSourceTime: sessionEnd)
        await writer.finishWriting()
        guard writer.status == .completed else { failed = true; throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
        return written
    }
}
