#if DEBUG
import AVFoundation
import BOKKICore
import Foundation

/// `-mixcheck`: measures the preview's sound instead of listening to it.
///
/// Two test movies are made here, one with a steady 440 Hz tone and one with 1000 Hz. They go into the editor the way any
/// video does (`EditorModel.load`, no Photos needed: the files are handed over as already fetched), are edited, and the
/// preview's own player item (`makeItem`) is read with its audio mix (`AVAssetReaderAudioMixOutput`). The level of each tone
/// in every 10 ms of the mixed sound is the gain the mix applied to the cut that plays that tone, so a cross-fade, a fade, a
/// volume step and a muted cut can each be read off as a curve and compared with the edit: fades are straight ramps at the
/// cut's ends, a dissolve is a straight cross-fade over its length, and a cut's volume holds from its first sample to its last.
///
/// What this is not: the sound out of the speaker. It is the same mix the player gets, rendered by the reader.
/// Result: `Documents/mixcheck.log` and `mixcheck.done`.
@MainActor
enum MixCheck {
    struct CutEdit {
        var tone: Int                      // 0: 440 Hz, 1: 1000 Hz
        var volume = 1.0, muted = false, fadeIn = 0.0, fadeOut = 0.0, speed = 1.0
        var dissolveAfter = 0.0            // into the next cut
    }
    struct Scenario { var name: String; var cuts: [CutEdit]; var readFromMiddle = false; var tolerance = 0.05 }

    static let tones = [440.0, 1000.0]
    static let amplitude = 0.25
    static var reference = [0.25, 0.25]
    static let scenarios = [
        Scenario(name: "dissolve 0.5 s", cuts: [CutEdit(tone: 0, dissolveAfter: 0.5), CutEdit(tone: 1)]),
        Scenario(name: "fades of 1 s around a 0.5 s dissolve", cuts: [CutEdit(tone: 0, fadeOut: 1, dissolveAfter: 0.5), CutEdit(tone: 1, fadeIn: 1)]),
        Scenario(name: "dissolve 1 s, volumes 0.5 and 1.5, fades 0.3 s", cuts: [CutEdit(tone: 0, volume: 0.5, fadeOut: 0.3, dissolveAfter: 1), CutEdit(tone: 1, volume: 1.5, fadeIn: 0.3)]),
        Scenario(name: "dissolve 0.5 s into a 2x cut", cuts: [CutEdit(tone: 0, dissolveAfter: 0.5), CutEdit(tone: 1, speed: 2)]),
        Scenario(name: "dissolve 0.5 s, played from the middle of it", cuts: [CutEdit(tone: 0, dissolveAfter: 0.5), CutEdit(tone: 1)], readFromMiddle: true),
        Scenario(name: "plain join, volume 1 then 0.25", cuts: [CutEdit(tone: 0), CutEdit(tone: 1, volume: 0.25)]),
        Scenario(name: "plain join, volume 0.5 then 1.5, same tone", cuts: [CutEdit(tone: 0, volume: 0.5), CutEdit(tone: 0, volume: 1.5)]),
        Scenario(name: "a muted cut between two others", cuts: [CutEdit(tone: 0), CutEdit(tone: 1, muted: true), CutEdit(tone: 0)]),
        Scenario(name: "a muted cut after a dissolve", cuts: [CutEdit(tone: 0, dissolveAfter: 0.5), CutEdit(tone: 1), CutEdit(tone: 0, muted: true), CutEdit(tone: 1)]),
    ]

    static func run(library: PhotoLibrary) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let logURL = docs.appendingPathComponent("mixcheck.log")
        try? FileManager.default.removeItem(at: logURL)
        try? FileManager.default.removeItem(at: docs.appendingPathComponent("mixcheck.done"))
        func log(_ text: String) {
            print("MIXCHECK " + text)
            let line = text + "\n"
            if let handle = try? FileHandle(forWritingTo: logURL) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() } else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
        }
        defer { try? "done".write(to: docs.appendingPathComponent("mixcheck.done"), atomically: true, encoding: .utf8) }
        do {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("mixcheck")
            try? FileManager.default.removeItem(at: work)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            var movies: [URL] = []
            for (k, hz) in tones.enumerated() {
                let url = work.appendingPathComponent("tone-\(k).mov")
                try await makeToneMovie(hz: hz, seconds: 6, to: url)
                movies.append(url)
            }
            log("system: \(ProcessInfo.processInfo.operatingSystemVersionString)")
            // each tone's own level through the same reader, from two cuts joined and left alone
            reference = [amplitude, amplitude]
            _ = try await run(Scenario(name: "reference", cuts: [CutEdit(tone: 0), CutEdit(tone: 1)]), movies: movies, work: work, library: library, log: { _ in }, calibrate: true)
            log(String(format: "reference level of the tones as read back: 440 Hz %.4f, 1000 Hz %.4f (written at %.2f)", reference[0], reference[1], amplitude))
            var failures = 0
            for scenario in scenarios {
                let ok = try await run(scenario, movies: movies, work: work, library: library, log: log)
                if !ok { failures += 1 }
            }
            log(failures == 0 ? "ALL PASS (\(scenarios.count) scenarios)" : "FAILED \(failures) of \(scenarios.count)")
        } catch {
            log("ERROR \(error)")
        }
    }

    private static func run(_ scenario: Scenario, movies: [URL], work: URL, library: PhotoLibrary, log: (String) -> Void, calibrate: Bool = false) async throws -> Bool {
        // the edit, opened like any project whose videos are already on disk
        var project = EditProject(name: "mixcheck")
        var fetched: [UUID: AVURLAsset] = [:]
        for cut in scenario.cuts {
            let asset = AVURLAsset(url: movies[cut.tone])
            let clip = ClipRef(assetIdentifier: "mixcheck-\(cut.tone)", filename: movies[cut.tone].lastPathComponent, creationDate: nil,
                               pixelWidth: 320, pixelHeight: 240, duration: RationalTime(try await asset.load(.duration)))
            project.addClip(clip)
            fetched[clip.id] = asset
        }
        let storeDir = work.appendingPathComponent("store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let model = EditorModel(project: project, isNew: false, library: library, store: ProjectStore(directory: storeDir), prefetched: fetched)
        await model.load()
        guard model.project.cuts.count == scenario.cuts.count, model.previewItemForCheck(kept: true) != nil else {
            log("FAIL \(scenario.name): the test movies did not open (\(model.loadState), \(model.errorMessage ?? "no message"))"); return false
        }
        let ids = model.project.cuts.map(\.id)
        var editError: String?
        let edited = model.perform { p in
            for (k, cut) in scenario.cuts.enumerated() {
                do {
                    if cut.speed != 1 { _ = try p.setSpeed(cut.speed, cutID: ids[k]) }
                    if cut.fadeIn > 0 || cut.fadeOut > 0 { _ = try p.setFades(fadeIn: cut.fadeIn, fadeOut: cut.fadeOut, cutID: ids[k]) }
                    if cut.volume != 1 { _ = try p.setVolume(cut.volume, cutID: ids[k]) }
                    if cut.muted { _ = try p.setMuted(true, cutID: ids[k]) }
                    if cut.dissolveAfter > 0 { _ = try p.setTransition(cut.dissolveAfter, afterCutID: ids[k]) }
                } catch { editError = "cut \(k + 1): \(error)"; throw error }
            }
        }
        guard edited, editError == nil else { log("FAIL \(scenario.name): the edit was refused (\(editError ?? model.errorMessage ?? "?"))"); return false }
        guard let item = model.previewItemForCheck(kept: true), let mix = item.audioMix else { log("FAIL \(scenario.name): no preview item or no audio mix"); return false }

        // the edit as the project holds it (lengths and dissolves are on the frame grid), and the gains that follow from it
        let p = model.project
        struct Placed { var start: Double; var end: Double; var length: Double; var skip: Double; var dissolve: Double; var volume: Double; var fadeIn: Double; var fadeOut: Double; var tone: Int }
        var placed: [Placed] = []
        var cursor = 0.0
        for (k, cut) in p.cuts.enumerated() {
            let length = cut.timelineDuration.seconds
            let skip = k > 0 && p.canDissolve(afterCutAt: k - 1) ? p.dissolveLength(afterCutAt: k - 1).seconds : 0
            let dissolve = p.canDissolve(afterCutAt: k) ? p.dissolveLength(afterCutAt: k).seconds : 0
            placed.append(Placed(start: cursor, end: cursor + length - skip, length: length, skip: skip, dissolve: dissolve,
                                 volume: cut.effectiveVolume, fadeIn: cut.fadeIn, fadeOut: cut.fadeOut, tone: scenario.cuts[k].tone))
            cursor += length - skip
        }
        let total = cursor
        func envelope(_ c: Placed, _ u: Double) -> Double {
            (c.fadeIn > 0 ? min(1, max(0, u / c.fadeIn)) : 1) * (c.fadeOut > 0 ? min(1, max(0, (c.length - u) / c.fadeOut)) : 1)
        }
        /// The expected level of each tone at `t`: the cut on the main track, and the next cut's head under a dissolve.
        func expected(_ t: Double) -> [Double] {
            var out = [0.0, 0.0]
            for (k, c) in placed.enumerated() where t >= c.start && t < c.end {
                let u = c.skip + (t - c.start)
                let cross = c.dissolve > 0 && u >= c.length - c.dissolve ? 1 - (u - (c.length - c.dissolve)) / c.dissolve : 1
                out[c.tone] += c.volume * envelope(c, u) * cross
                if c.dissolve > 0, t >= c.end - c.dissolve, k + 1 < placed.count {
                    let next = placed[k + 1], w = t - (c.end - c.dissolve)
                    out[next.tone] += next.volume * envelope(next, w) * (w / c.dissolve)
                }
            }
            return out
        }
        // where the level may jump, or bends sharply: left out of the comparison (a window across a step reads the average)
        var edges: [Double] = []
        for c in placed { edges += [c.start, c.end, c.end - c.dissolve] }

        let asset = item.asset
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        var from = 0.0
        if scenario.readFromMiddle, let first = placed.first(where: { $0.dissolve > 0 }) { from = first.end - first.dissolve * 0.6 }
        let samples = try read(asset, tracks: tracks, mix: mix, from: from, to: total)
        let window = 480
        if calibrate {
            // the middle four seconds of each cut, one tone each
            for (n, c) in placed.enumerated() where n < 2 {
                var sum = 0.0, count = 0
                var k = Int((c.start + 1) * 48_000)
                while Double(k + window) / 48_000 < c.end - 1 { sum += levels(samples, k, window, at: 0)[c.tone]; count += 1; k += window }
                if count > 0, sum > 0 { reference[c.tone] = sum / Double(count) }
            }
            return true
        }
        var worst = (deviation: 0.0, time: 0.0, tone: 0, got: 0.0, want: 0.0)
        var counted = 0
        var curve: [String] = []
        let interesting = edges.filter { $0 > 0.01 && $0 < total - 0.01 }
        var k = 0
        while k + window <= samples.count {
            let t = from + Double(k + window / 2) / 48_000
            let both = levels(samples, k, window, at: from)
            let got = [both[0] / reference[0], both[1] / reference[1]]
            let want = expected(t)
            let nearEdge = edges.contains { abs($0 - t) < 0.03 } || t < from + 0.05 || t > total - 0.05
            if !nearEdge {
                counted += 1
                for tone in 0..<2 where abs(got[tone] - want[tone]) > worst.deviation {
                    worst = (abs(got[tone] - want[tone]), t, tone, got[tone], want[tone])
                }
            }
            if (k / window) % 5 == 0, interesting.contains(where: { t > $0 - 0.75 && t < $0 + 0.45 }) || interesting.isEmpty && (k / window) % 50 == 0 {
                curve.append(String(format: "%.2f %.2f/%.2f %.2f/%.2f", t, got[0], want[0], got[1], want[1]))
            }
            k += window
        }
        let pass = counted > 50 && worst.deviation <= scenario.tolerance
        log(String(format: "%@ %@: %d windows of 10 ms, worst difference %.3f (%.0f Hz at %.3f s: measured %.3f, expected %.3f)",
                   pass ? "PASS" : "FAIL", scenario.name, counted, worst.deviation, tones[worst.tone], worst.time, worst.got, worst.want))
        log("  cuts on the timeline: " + placed.map { String(format: "%.3f-%.3f%@", $0.start, $0.end, $0.dissolve > 0 ? String(format: " (dissolve %.3f)", $0.dissolve) : "") }.joined(separator: ", "))
        log("  time 440Hz measured/expected 1000Hz measured/expected: " + curve.joined(separator: " | "))
        return pass
    }

    /// The amplitudes of the two tones in `samples[k..<k+count]`, by least squares on a sine and a cosine of each.
    private static func levels(_ samples: [Float], _ k: Int, _ count: Int, at from: Double) -> [Double] {
        var m = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 4), v = [Double](repeating: 0, count: 4)
        for i in k..<(k + count) {
            let t = from + Double(i) / 48_000
            let basis = [sin(2 * .pi * tones[0] * t), cos(2 * .pi * tones[0] * t), sin(2 * .pi * tones[1] * t), cos(2 * .pi * tones[1] * t)]
            for r in 0..<4 { v[r] += basis[r] * Double(samples[i]); for c in 0..<4 { m[r][c] += basis[r] * basis[c] } }
        }
        for p in 0..<4 {
            var best = p
            for r in (p + 1)..<4 where abs(m[r][p]) > abs(m[best][p]) { best = r }
            m.swapAt(p, best); v.swapAt(p, best)
            guard abs(m[p][p]) > 1e-12 else { return [0, 0] }
            for r in (p + 1)..<4 { let f = m[r][p] / m[p][p]; for c in p..<4 { m[r][c] -= f * m[p][c] }; v[r] -= f * v[p] }
        }
        var x = [Double](repeating: 0, count: 4)
        for p in stride(from: 3, through: 0, by: -1) { var s = v[p]; for c in (p + 1)..<4 { s -= m[p][c] * x[c] }; x[p] = s / m[p][p] }
        return [(x[0] * x[0] + x[1] * x[1]).squareRoot(), (x[2] * x[2] + x[3] * x[3]).squareRoot()]
    }

    private static func read(_ asset: AVAsset, tracks: [AVAssetTrack], mix: AVAudioMix, from: Double, to: Double) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), end: CMTime(seconds: to, preferredTimescale: 48_000))
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
        ])
        output.audioMix = mix
        output.audioTimePitchAlgorithm = .spectral                          // as the preview item plays it
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        let total = Int(((to - from) * 48_000).rounded())
        var samples = [Float](repeating: 0, count: total)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            let offset = Int(((CMSampleBufferGetPresentationTimeStamp(buffer).seconds - from) * 48_000).rounded())
            for i in 0..<chunk.count where offset + i >= 0 && offset + i < total { samples[offset + i] = chunk[i] }
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
        return samples
    }

    /// A small movie (320×240, 30 fps, grey) whose sound is one steady tone, in the same sound format the camera writes (AAC).
    private static func makeToneMovie(hz: Double, seconds: Int, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 400_000, AVVideoMaxKeyFrameIntervalKey: 30, AVVideoAllowFrameReorderingKey: false],
        ])
        videoIn.mediaTimeScale = 600
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240,
        ])
        let rate = 48_000
        let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
        ])
        writer.add(videoIn); writer.add(audioIn)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
                                               mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        guard let format else { throw CocoaError(.fileWriteUnknown) }
        let frames = seconds * 30, total = seconds * rate
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            group.enter()
            var frame = 0
            videoIn.requestMediaDataWhenReady(on: DispatchQueue(label: "mixcheck.video")) {
                while videoIn.isReadyForMoreMediaData {
                    guard frame < frames, let pool = adaptor.pixelBufferPool else { videoIn.markAsFinished(); group.leave(); return }
                    var buffer: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                    guard let buffer else { videoIn.markAsFinished(); group.leave(); return }
                    CVPixelBufferLockBaseAddress(buffer, [])
                    if let base = CVPixelBufferGetBaseAddress(buffer) { memset(base, 0x60, CVPixelBufferGetDataSize(buffer)) }
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                    if !adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame) * 20, timescale: 600)) { videoIn.markAsFinished(); group.leave(); return }
                    frame += 1
                }
            }
            group.enter()
            var sample = 0
            audioIn.requestMediaDataWhenReady(on: DispatchQueue(label: "mixcheck.audio")) {
                while audioIn.isReadyForMoreMediaData {
                    let n = min(1024, total - sample)
                    guard n > 0 else { audioIn.markAsFinished(); group.leave(); return }
                    var samples = [Float](repeating: 0, count: n * 2)
                    for i in 0..<n {
                        let value = Float(amplitude * sin(2 * .pi * hz * Double(sample + i) / Double(rate)))
                        samples[2 * i] = value; samples[2 * i + 1] = value
                    }
                    let bytes = samples.count * 4
                    var block: CMBlockBuffer?
                    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                       offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
                    var buffer: CMSampleBuffer?
                    if let block {
                        _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
                        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: n,
                                                                             presentationTimeStamp: CMTime(value: Int64(sample), timescale: Int32(rate)), packetDescriptions: nil, sampleBufferOut: &buffer)
                    }
                    guard let buffer, audioIn.append(buffer) else { audioIn.markAsFinished(); group.leave(); return }
                    sample += n
                }
            }
            group.notify(queue: .global()) { done.resume() }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
#endif
