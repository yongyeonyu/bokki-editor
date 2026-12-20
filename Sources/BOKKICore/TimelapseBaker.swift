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
        // pictures closer together than about two key frame gaps are read in one run: a reset per picture would decode
        // from the key frame before each one, the same stretch again and again (30 s of 2 s GOP footage at 0.5 s decoded
        // twice over, 2026-11-28)
        let keyGap = grid.syncTimes.count > 1 ? CMTimeSubtract(grid.syncTimes[grid.syncTimes.count - 1], grid.syncTimes[0]).seconds / Double(grid.syncTimes.count - 1) : range.duration.seconds
        let inOneRun = picks == nil && timelapse.interval.seconds <= 2 * keyGap
        let written = try await write(asset: asset, times: times, copy: picks != nil, inOneRun: inOneRun, fps: timelapse.fps, to: temp, progress: progress)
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
            let grid = (provider as? FileSourceProvider)?.currentGrid(for: segment.source)
            let made = try await bake(asset: asset, source: segment.source, range: segment.range, timelapse: timelapse, grid: grid)
            var ref = SourceRef(url: made.url)
            ref.fill = segment.source.fill
            ref.adjust = segment.source.adjust
            var replaced = CutSegment(source: ref, start: RationalTime(.zero), end: RationalTime(timelapse.timelineDuration(sourceDuration: segment.sourceDuration)))
            replaced.transitionOut = nil
            replaced.look = segment.look                    // the look goes onto the made timelapse (`LookBaker`, next)
            result.segments[i] = replaced
        }
        return result
    }

    // MARK: - Writing

    /// Writes one picture per time in `times` (movie times of `asset`), `1/fps` apart from zero, and silence as long as
    /// the pictures where the footage has sound. `copy`: the times are key frames and their samples are copied unchanged.
    ///
    /// Two passes: the pictures alone, then (when the footage has sound) those pictures copied with silence beside them.
    /// Writing both tracks in one pass stalled for good: the writer held the pictures back for sound while the loop only
    /// gave sound with pictures, and offering silence while waiting moved the stall from picture 27 to 41 of 60 without
    /// ending it (30 s of footage at 0.5 s / 24 fps, re-encoded; the owner's iPhone, 2026-11-28). Pictures alone never
    /// stall; the second pass feeds each track whenever the writer asks for it.
    static func write(asset: AVAsset, times: [CMTime], copy: Bool, inOneRun: Bool = false, fps: Int, to url: URL, progress: (@Sendable (Double) -> Void)?) async throws -> Int {
        let timescale: CMTimeScale = 600 % fps == 0 ? 600 : CMTimeScale(fps * 100)
        guard let audio = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)) else {
            return try await writePictures(asset: asset, times: times, copy: copy, inOneRun: inOneRun, fps: fps, timescale: timescale, to: url, progress: progress)
        }
        let pictures = url.deletingPathExtension().appendingPathExtension("pictures.mov")
        defer { try? FileManager.default.removeItem(at: pictures) }
        let written = try await writePictures(asset: asset, times: times, copy: copy, inOneRun: inOneRun, fps: fps, timescale: timescale, to: pictures, progress: progress)
        // no picture: the file is empty and opening it for the sound would only say "Cannot Open"
        guard written > 0 else { return 0 }
        try await addSilence(to: pictures, like: audio, length: CMTime(value: CMTimeValue(written), timescale: CMTimeScale(fps)), timescale: timescale, writing: url)
        return written
    }

    /// The pictures alone (no sound track). `inOneRun`: the footage from the first time to the last is decoded once, in
    /// order, instead of a sliver read from the key frame before each time.
    static func writePictures(asset: AVAsset, times: [CMTime], copy: Bool, inOneRun: Bool, fps: Int, timescale: CMTimeScale, to url: URL,
                              progress: (@Sendable (Double) -> Void)?) async throws -> Int {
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
        reader.add(output)
        // a sliver from each time: the reader starts at the key frame before it and hands out what lies in the sliver
        let sliver = CMTime(value: 1, timescale: 1200)
        let ranges = times.map { CMTimeRange(start: $0, duration: sliver) }
        guard let first = ranges.first, let last = ranges.last else { return 0 }
        reader.timeRange = inOneRun ? CMTimeRange(start: first.start, end: last.end) : first
        output.supportsRandomAccess = !inOneRun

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

        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the footage.", "영상을 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start the timelapse.", "타임랩스를 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        var failed = false
        defer { if failed || writer.status != .completed { writer.cancelWriting() } }

        /// A writer that takes nothing for 30 s is an error, not a wait forever.
        func waitUntilReady(picture: Int) async throws {
            let since = Date()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
                if Date().timeIntervalSince(since) > 30 {
                    throw CoreError(tr("Making the timelapse stopped at picture \(picture + 1) of \(times.count) (the writer took nothing for 30 s).",
                                       "타임랩스 만들기가 \(times.count)장 중 \(picture + 1)번째에서 멈췄습니다(30초 동안 기록이 진행되지 않음)."))
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }

        var written = 0
        var next = 0                       // the time being looked for
        var reset = false
        var sliverIndex = 1                // the next sliver to ask the reader for
        var tookFromThisRead = false       // copy: the key frame this sliver starts at has been taken
        while next < times.count {
            try Task.checkCancellation()
            guard let sample = output.copyNextSampleBuffer() else {
                if reader.status == .failed { failed = true; throw reader.error ?? CoreError(tr("Couldn't read the footage.", "영상을 읽지 못했습니다.")) }
                // one sliver at a time: given several at once, a decoding output stops after the first and never returns
                guard !inOneRun, sliverIndex < ranges.count else { break }
                while sliverIndex < ranges.count, sliverIndex < next { sliverIndex += 1 }
                guard sliverIndex < ranges.count else { break }
                reset = true
                tookFromThisRead = false
                output.reset(forReadingTimeRanges: [NSValue(timeRange: ranges[sliverIndex])])
                sliverIndex += 1
                continue
            }
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            if copy {
                // a sliver read starts at the key frame it asks for, and its first sample is that key frame. Its time is not
                // compared: copied samples carry the time stored in the file, which the edit list can move from the time shown
                // (the app's sample mp4s store their first picture at 2/24 s and show it at 0, so the copy looked for 0,
                // matched nothing, wrote no picture and failed with "Cannot Open": 5 s · 24 fps, owner's iPhone, 2026-12-02)
                let attachments = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
                guard !tookFromThisRead, !(attachments?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false) else { continue }
                tookFromThisRead = true
            } else {
                // a reset reader stamps its samples with a new epoch, and CMTimeCompare orders epochs before values
                var pts = CMSampleBufferGetPresentationTimeStamp(sample)
                pts.epoch = 0
                // skip what the reader hands out before the wanted time (a decoder's lead-in, a sample decoded before it)
                while next < times.count, CMTimeCompare(pts, CMTimeAdd(times[next], sliver)) >= 0 { next += 1 }   // a missed time: counted short below
                guard next < times.count, abs(CMTimeSubtract(pts, times[next]).seconds) < 0.0005 else { continue }
            }
            let at = CMTime(value: CMTimeValue(written), timescale: CMTimeScale(fps))
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(fps)), presentationTimeStamp: at, decodeTimeStamp: copy ? at : .invalid)
            var stamped: CMSampleBuffer?
            guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &stamped) == noErr,
                  let stamped else { continue }
            try await waitUntilReady(picture: written)
            guard input.append(stamped) else { failed = true; input.markAsFinished(); throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
            written += 1
            next += 1
            progress?(Double(written) / Double(times.count))
        }
        if reset { output.markConfigurationAsFinal() }
        input.markAsFinished()
        reader.cancelReading()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(written), timescale: CMTimeScale(fps)))
        await writer.finishWriting()
        guard writer.status == .completed else { failed = true; throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
        return written
    }

    /// `pictures` copied unchanged into `url` with `length` of silence in `audio`'s format beside them, so the made clip
    /// joins cuts with sound as a copy. Each track is fed on its own queue whenever the writer asks for it.
    static func addSilence(to pictures: URL, like audio: AVAssetTrack, length: CMTime, timescale: CMTimeScale, writing url: URL) async throws {
        let asset = AVURLAsset(url: pictures)
        guard let video = try await asset.loadTracks(withMediaType: .video).first, let format = try await video.load(.formatDescriptions).first else {
            throw CoreError(tr("Couldn't prepare the timelapse.", "타임랩스를 준비하지 못했습니다."))
        }
        let transform = try await video.load(.preferredTransform)
        let write = try await Renderer.audioSettings(for: audio).1
        let rate = (write[AVSampleRateKey] as? Double) ?? 48_000, channels = (write[AVNumberOfChannelsKey] as? Int) ?? 2
        var asbd = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
                                               mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var made: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &made) == noErr,
              let pcm = made else { throw CoreError(tr("Couldn't prepare the timelapse.", "타임랩스를 준비하지 못했습니다.")) }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieTimeScale = timescale
        let pictureIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        pictureIn.transform = transform
        pictureIn.expectsMediaDataInRealTime = false
        pictureIn.mediaTimeScale = timescale
        writer.add(pictureIn)
        let soundIn = AVAssetWriterInput(mediaType: .audio, outputSettings: write)
        soundIn.expectsMediaDataInRealTime = false
        writer.add(soundIn)
        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Couldn't read the timelapse.", "타임랩스를 읽지 못했습니다.")) }
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't start the timelapse.", "타임랩스를 시작하지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)

        final class State: @unchecked Sendable {
            let lock = NSLock()
            var open = 2
            var soundAt = CMTime.zero
            var appendFailed = false
            var done: CheckedContinuation<Void, Never>?
            /// Blocks running now: the wait ends only when none is, so nothing appends after it has ended.
            var inside = 0
            /// One track has finished; the second one to finish ends the wait (when its block returns).
            func finish(_ input: AVAssetWriterInput, failed: Bool = false) {
                input.markAsFinished()
                lock.lock()
                // a failed append ends the wait: the failed writer never asks the other track for data again
                if failed { appendFailed = true; open = 0 } else { open -= 1 }
                lock.unlock()
            }
            /// A block starts; false once the wait is over (a failed append ended it).
            func enter() -> Bool {
                lock.lock(); defer { lock.unlock() }
                guard open > 0 else { return false }
                inside += 1
                return true
            }
            /// A block returns: the last one out after both tracks ended resumes the wait.
            func exit() {
                lock.lock()
                inside -= 1
                let resume = open <= 0 && inside == 0 ? done : nil
                if resume != nil { done = nil }
                lock.unlock()
                resume?.resume()
            }
        }
        let state = State()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            state.done = done
            pictureIn.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.timelapse.pictures")) {
                guard state.enter() else { return }
                defer { state.exit() }
                while pictureIn.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else { state.finish(pictureIn, failed: reader.status == .failed); return }
                    guard pictureIn.append(sample) else { state.finish(pictureIn, failed: true); return }
                }
            }
            soundIn.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.timelapse.silence")) {
                guard state.enter() else { return }
                defer { state.exit() }
                while soundIn.isReadyForMoreMediaData {
                    guard CMTimeCompare(state.soundAt, length) < 0 else { state.finish(soundIn); return }
                    let to = CMTimeMinimum(CMTimeAdd(state.soundAt, CMTime(value: 1, timescale: 10)), length)
                    guard let quiet = Renderer.silence(from: state.soundAt, to: to, format: pcm) else { state.finish(soundIn); return }
                    guard soundIn.append(quiet) else { state.finish(soundIn, failed: true); return }
                    state.soundAt = to
                }
            }
        }
        reader.cancelReading()
        guard !state.appendFailed, writer.status == .writing else {
            writer.cancelWriting()
            throw writer.error ?? reader.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다."))
        }
        // the session ends on the sample the last picture ends in (rounded up): 10 pictures at 30 fps are 10,666⅔ samples at
        // 32 kHz, and silence cut to 10,666 left a gap under a tick that pulled the next cut's sound a tick early
        writer.endSession(atSourceTime: CMTimeMaximum(length, CMTimeConvertScale(length, timescale: CMTimeScale(rate), method: .roundTowardPositiveInfinity)))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Writing the timelapse failed.", "타임랩스를 쓰지 못했습니다.")) }
    }
}
