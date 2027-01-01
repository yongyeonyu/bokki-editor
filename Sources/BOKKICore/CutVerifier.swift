import AVFoundation
import CryptoKit

/// Proves an exported cut matches its plan, per segment and per track.
///
/// Video: the frames shown for a segment must be byte-identical to the source's frames in that range,
/// and each must appear on the output's MOVIE timeline at exactly (source time - segment start +
/// segment output start), compared as exact rationals after mapping through the output's edit list.
/// Hidden lead-in frames (kept so the first shown frame can be decoded) must match byte for byte.
///
/// Audio: the decoded PCM of the segment must match the source's decoded PCM sample for sample
/// (AAC decoders differ only by float rounding, so a tiny tolerance is used). Formats that cannot be
/// decoded to PCM (e.g. spatial audio) are compared packet by packet instead, so nothing passes unchecked.
/// Any shift of the audio relative to the movie timeline would show up as a large difference.
///
/// Video and audio are both checked against the same segment start, so A/V alignment equals the original's.
public enum CutVerifier {
    // Keep blocking reader loops off the caller actor and propagate cancellation
    // to them. A cancelled verification must never publish a successful report.
    static func readChecked<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let job = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try operation()
        }
        return try await withTaskCancellationHandler {
            let result = try await job.value
            try Task.checkCancellation()
            return result
        } onCancel: { job.cancel() }
    }

    static let pcmTolerance: Float = 2e-6
    /// Frames decoded on each side of a join of stream copies (more than a B-frame's reach, a fraction of a GOP).
    static let joinDecodeFrames = 8

    /// Decodes the first and the last few frames of a copied stretch where it meets another segment, in the output and in the
    /// source, and fails the segment when a picture is missing or differs. The byte check above proves every frame's data and
    /// time; this proves the decoder gets the same pictures out of them, which a B-frame beside a join needs its reference
    /// frames for. A failure makes the fallback re-encode the cut.
    static func checkJoinDecodes(src: AVAsset, track: AVAssetTrack, output: AVAsset, copy: CMTimeRange, outCopyStart: CMTime, grid: FrameGrid,
                                 joinBefore: Bool, joinAfter: Bool, label: String,
                                 ok: (String) -> Void, fail: (String) -> Void) async throws {
        // only footage with frame reordering (B-frames) has frames that refer to pictures across the join; for the rest the
        // bytes and the hidden lead-in frames checked above already fix every picture
        guard grid.hasReordering, joinBefore || joinAfter else { return }
        let shown = grid.frameTimes(in: copy)
        guard !shown.isEmpty else { return }
        let k = joinDecodeFrames
        var windows: [(name: String, range: CMTimeRange)] = []
        if joinBefore { windows.append((tr("start", "시작"), CMTimeRange(start: copy.start, end: shown.count > k ? shown[shown.startIndex + k] : copy.end))) }
        if joinAfter {
            let from = shown[max(shown.endIndex - k, shown.startIndex)]
            // Avoid a second seek on short 720p clips. Larger pictures keep the
            // two edge windows so we do not pay for decoding the middle.
            var combine = shown.count <= 2 * k
            if joinBefore, !combine, shown.count <= 4 * k, let size = try? await track.load(.naturalSize) {
                combine = size.width > 0 && size.height > 0 && size.width * size.height <= 1280 * 720
            }
            if !joinBefore || !combine { windows.append((tr("end", "끝"), CMTimeRange(start: from, end: copy.end))) }
            else if let first = windows.first { windows[0].range = CMTimeRange(start: first.range.start, end: copy.end) }   // For short clips decode through the middle instead of seeking twice.
        }
        let shift = CMTimeSubtract(outCopyStart, copy.start)
        var decoded = 0
        for window in windows {
            let outRange = CMTimeRange(start: CMTimeAdd(window.range.start, shift), duration: window.range.duration)
            let match = try await QualityVerifier.decodeMatch(source: src, sourceRange: window.range, output: output, outputRange: outRange)
            if !match.ok {
                fail("\(label): " + String(format: tr("the frames at the %@ of the join don't decode as in the source (%d of %d pictures, worst %.1f dB)",
                                                         "이음매 %@ 부분의 프레임이 원본과 다르게 디코딩됩니다 (%d/%d장, 최저 %.1f dB)"), window.name, match.matched, match.expected, match.minimumPSNR))
                return
            }
            decoded += match.expected
        }
        ok("\(label): " + tr("\(decoded) frames beside the join decode to the source's pictures", "이음매 옆 프레임 \(decoded)장이 원본과 같은 그림으로 디코딩됨"))
    }

    public static func verify(
        plan: EditPlan,
        output: URL,
        options: ExportOptions = ExportOptions(),
        provider: SourceAssetProvider = FileSourceProvider(),
        references: [Int: [QualityVerifier.Reference]] = [:],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> VerifyReport {
        let outAsset = AVURLAsset(url: output)
        let sources = SourceAssets(provider: provider)
        var findings: [VerifyFinding] = []
        func ok(_ text: String) { findings.append(VerifyFinding(.ok, text, segment: nil)) }
        func note(_ text: String) { findings.append(VerifyFinding(.note, text, segment: nil)) }
        func fail(_ text: String) { findings.append(VerifyFinding(.failure, text, segment: nil)) }

        let outDuration = try await outAsset.load(.duration)
        // The file keeps its length in whole movie ticks (1/timescale s): a cut that ends between two ticks can come out one
        // tick short, so one tick is allowed. Frames and sound are checked on their own.
        let lengthTolerance = 1 / Double(max(outDuration.timescale, 1))
        // (plus a nanosecond against floating-point error: a difference of exactly one tick is still one tick)
        if abs(outDuration.seconds - plan.totalDuration.seconds) <= lengthTolerance + 1e-9 || CMTimeCompare(outDuration, plan.totalDuration) == 0 {
            ok(String(format: tr("Total length: %.6f s (matches the plan exactly)", "총 길이: %.6f초 (계획과 정확히 일치)"), outDuration.seconds))
        } else {
            fail(String(format: tr("Total length mismatch: output %.6f s / plan %.6f s", "총 길이 불일치: 결과 %.6f초 / 계획 %.6f초"), outDuration.seconds, plan.totalDuration.seconds))
        }

        let originals = plan.originalSources
        let join = try await Compatibility.analyse(originals, weights: plan.sourceWeights, provider: provider)
        let inventoryReference = join?.reference
        // Reuse track metadata only within this verification. Payloads are still checked per cut.
        var timings = [SourceRef: SoundWindow]()
        for segment in plan.segments where timings[segment.source] == nil {
            try Task.checkCancellation()
            let asset = try await sources.asset(for: segment.source)
            timings[segment.source] = try await SoundWindow(asset)
        }
        let audible = plan.segments.map { timings[$0.source]?.overlaps($0.range) == true }
        try await inventory(plan: plan, reference: inventoryReference, sources: sources, output: outAsset,
                            soundExpected: audible.contains(true), ok: ok, note: note, fail: fail)

        let starts = plan.outputStarts
        // Conformed cuts are checked against the reference clip (the format with the most kept footage), as the exporter chose it.
        let reference = inventoryReference ?? plan.sources[0]
        let firstAsset = try await sources.asset(for: reference)
        let srcFirstVideoTrack = try await firstAsset.loadTracks(withMediaType: .video).first
        let grids = try await CutExporter.loadGrids(plan, assets: sources)
        let conform = CutExporter.conformedSources(plan: plan, options: options, issues: join?.issues ?? [])
        let resolved = ExportPlanner.resolve(plan: plan, grids: grids, options: options, conform: conform)
        let outVideo = try await outAsset.loadTracks(withMediaType: .video)
        let outAudio = try await outAsset.loadTracks(withMediaType: .audio)
        let outMapping = MediaEditIndex(segments: try await outVideo.first?.load(.segments) ?? [])
        let referenceMapping = MediaEditIndex(segments: try await srcFirstVideoTrack?.load(.segments) ?? [])
        let forcedFailure = ProcessInfo.processInfo.environment["BOKKI_TEST_FAIL_COPY"].flatMap(Int.init)
        // Budget readers across segments AND tracks. For smaller pictures
        // keep parallel segments. For 4K overlap PCM with the video checks
        // without starting another pair of video decoders on the phone.
        let count = plan.segments.count
        var workers = 1
        var overlapTracks = false
        if count >= 2, provider is FileSourceProvider, plan.sources.count == 1,
           resolved.allSatisfy({ $0.copy != nil && $0.head == nil && $0.tail == nil && !$0.renderAll && !$0.renderAudio && $0.segment.duration.seconds <= 30 }),
           let size = try? await srcFirstVideoTrack?.load(.naturalSize),
           size.width > 0, size.height > 0, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue {
            let pixels = size.width * size.height
            #if os(macOS)
            workers = pixels <= 1920 * 1080 ? 4 : (pixels <= 4096 * 2160 && ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? 2 : 1)
            #else
            workers = pixels <= 1920 * 1080 ? 2 : 1
            #endif
            workers = min(count, workers, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
            overlapTracks = pixels > 1920 * 1080 && pixels <= 4096 * 2160 && outAudio.count == 1
        }
        let pipeline = overlapTracks
        @Sendable func videoChecks(_ i: Int) async throws -> [VerifyFinding] {
            try Task.checkCancellation()
            let segment = plan.segments[i]
            var results: [VerifyFinding] = []
            func ok(_ text: String) { results.append(VerifyFinding(.ok, text, segment: i)) }
            func note(_ text: String) { results.append(VerifyFinding(.note, text, segment: i)) }
            func fail(_ text: String) { results.append(VerifyFinding(.failure, text, segment: i)) }
            if forcedFailure == i, !resolved[i].renderAll { fail("\(tr("Segment", "구간")) \(i + 1): forced failure (test)") }
            let src = try await sources.asset(for: segment.source)
            let outRange = CMTimeRange(start: starts[i], duration: segment.duration)
            let label = String(format: tr("Segment %d (%.4f–%.4f s)", "구간 %d (%.4f~%.4f초)"), i + 1, segment.start.seconds, segment.end.seconds)

            // Video
            let video = segment.source == reference ? srcFirstVideoTrack : try await src.loadTracks(withMediaType: .video).first
            if let sv = video, let ov = outVideo.first {
                // Both sides are mapped through their own edit list, so a source that stores a B-frame
                // delay as an edit-list offset is compared on the same (movie) timeline as the output.
                let srcMapping = segment.source == reference ? referenceMapping : MediaEditIndex(segments: try await sv.load(.segments))
                let item = resolved[i]
                let videoLabel = "\(label) \(tr("video", "영상"))"

                if item.conform {
                    try await checkConformedVideo(output: outAsset, outputTrack: ov, segment: segment, firstVideo: srcFirstVideoTrack ?? sv, frameRate: options.output?.frameRate, outRange: outRange, label: videoLabel, ok: ok, note: note, fail: fail)
                } else if item.renderAll {
                    // A cut the fallback re-encoded on purpose (its copy failed verification) is a plain re-encode: a frame count or
                    // display time that differs from the source's frame grid by an edge frame is reported, not a reason to refuse.
                    let edgeNote: ((String) -> Void)? = item.forcedFallback ? { note($0 + " (" + tr("re-encoded instead of copied", "복사 대신 재인코딩") + ")") } : nil
                    try await checkRenderedVideo(src: src, sourceTrack: sv, output: outAsset, outputTrack: ov, segment: segment,
                                                 grid: grids[segment.source]!, outRange: outRange, label: videoLabel, references: references[i], ok: ok, note: note, fail: fail,
                                                 edgeFail: edgeNote)
                }

                // The copied part must be byte-identical and appear at exactly the same times.
                if let copy = item.copy {
                    let outCopy = CMTimeRange(start: CMTimeAdd(starts[i], item.headDuration), duration: copy.duration)
                    let a = try await videoFrames(asset: src, track: sv, range: copy, origin: copy.start, mapping: srcMapping)
                    let b = try await videoFrames(asset: outAsset, track: ov, range: outCopy, origin: outCopy.start, mapping: outMapping)
                    if let problem = compareVideo(a, b, tolerance: 1 / Double(max(outDuration.timescale, 1))) {
                        fail("\(videoLabel): \(tr("mismatch", "불일치")) — \(problem)")
                    } else {
                        ok("\(videoLabel): " + tr(
                            "\(a.shown.count) shown frames match in data and display time" + (a.hiddenHashes.isEmpty ? "" : " (\(a.hiddenHashes.count) hidden lead-in frames kept)"),
                            "보이는 프레임 \(a.shown.count)개 데이터·표시 시각 정확히 일치" + (a.hiddenHashes.isEmpty ? "" : " (숨김 선행 프레임 \(a.hiddenHashes.count)개 보존)")))
                    }
                    try await checkJoinDecodes(src: src, track: sv, output: outAsset, copy: copy, outCopyStart: outCopy.start, grid: grids[segment.source]!,
                                               joinBefore: i > 0 || item.head != nil, joinAfter: i < plan.segments.count - 1, label: videoLabel, ok: ok, fail: fail)
                }

                // The re-encoded head: same frames at the same times, nothing hidden, picture quality above the floor.
                if let head = item.head {
                    let outHead = CMTimeRange(start: starts[i], duration: head.duration)
                    var expected = grids[segment.source]!.frameTimes(in: head)
                        .map { CMTimeSubtract($0, head.start) }
                    // Variable-rate footage is re-encoded onto its frame grid (see Reencoder.renderOnGrid): the picture times
                    // are the grid times from the start of the head, not the source's own frame times.
                    if grids[segment.source]!.isVariableRate {
                        let v = sv
                        let rate = Double(try await v.load(.nominalFrameRate))
                        let count = max(1, Int((head.duration.seconds * rate + 1e-6).rounded(.down)))
                        // the expected grid times are exact to 1/90000 s: a coarser grid would add its own rounding to the comparison
                        expected = (0..<count).map { CMTime(seconds: Double($0) / rate, preferredTimescale: 90000) }
                    }
                    let b = try await videoTiming(asset: outAsset, track: ov, range: outHead, origin: outHead.start, mapping: outMapping)
                    if b.shown.isEmpty {
                        fail("\(videoLabel): " + tr("the re-encoded start has no picture", "재인코딩한 시작 부분에 영상이 없습니다"))
                    } else if b.shown.count != expected.count {
                        fail("\(videoLabel): " + tr("re-encoded start has \(b.shown.count) frames, expected \(expected.count)", "재인코딩한 시작 부분의 프레임이 \(b.shown.count)개입니다 (예상 \(expected.count)개)"))
                    } else if let bad = zip(expected, b.shown).enumerated().first(where: { abs(CMTimeSubtract($0.element.0, $0.element.1).seconds) > renderedTimeTolerance }) {
                        fail("\(videoLabel): " + String(format: tr("re-encoded frame %d display time is off by %+.4f ms", "재인코딩한 %d번째 프레임 표시 시각이 %+.4fms 어긋남"), bad.offset, CMTimeSubtract(bad.element.1, bad.element.0).seconds * 1000))
                    } else if b.hiddenCount > 0 {
                        fail("\(videoLabel): " + tr("deleted footage remains hidden in the file (\(b.hiddenCount) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(b.hiddenCount)프레임)"))
                    } else {
                        if grids[segment.source]!.isVariableRate {
                            // grid pictures are not the source's own frames, so they cannot be compared one by one
                            ok("\(videoLabel): " + tr("re-encoded onto the frame grid (\(expected.count) frames, nothing hidden)", "프레임 격자에 맞춰 재인코딩 (\(expected.count)프레임, 숨은 프레임 없음)"))
                        } else {
                        let stats = try await QualityVerifier.psnr(source: src, sourceRange: head, output: outAsset, outputRange: outHead)
                        let text = "\(videoLabel): " + String(format: tr(
                            "first %.2f s re-encoded to remove deleted footage: %d frames, display times exact, PSNR avg %.1f dB (min %.1f dB)",
                            "처음 %.2f초를 재인코딩해 지운 장면을 제거함: %d프레임, 표시 시각 정확, PSNR 평균 %.1f dB (최저 %.1f dB)"),
                            head.duration.seconds, stats.frames, stats.averagePSNR, stats.minimumPSNR)
                        if QualityVerifier.passes(stats) { note(text) } else { fail(text + " — " + tr("below the quality floor", "화질 기준 미달")) }
                        }
                    }
                }

                // The re-encoded tail (a cut that ends inside a B-frame reorder group): the same frames at the same times, nothing
                // hidden, picture quality above the floor.
                if let tail = item.tail {
                    let outTail = CMTimeRange(start: CMTimeAdd(starts[i], CMTimeAdd(item.headDuration, item.copy?.duration ?? .zero)), duration: tail.duration)
                    let expected = grids[segment.source]!.frameTimes(in: tail)
                        .map { CMTimeSubtract($0, tail.start) }
                    let b = try await videoTiming(asset: outAsset, track: ov, range: outTail, origin: outTail.start, mapping: outMapping)
                    if b.shown.count != expected.count {
                        fail("\(videoLabel): " + tr("re-encoded end has \(b.shown.count) frames, expected \(expected.count)", "재인코딩한 끝 부분의 프레임이 \(b.shown.count)개입니다 (예상 \(expected.count)개)"))
                    } else if let bad = zip(expected, b.shown).enumerated().first(where: { abs(CMTimeSubtract($0.element.0, $0.element.1).seconds) > renderedTimeTolerance }) {
                        fail("\(videoLabel): " + String(format: tr("re-encoded end frame %d display time is off by %+.4f ms", "재인코딩한 끝 %d번째 프레임 표시 시각이 %+.4fms 어긋남"), bad.offset, CMTimeSubtract(bad.element.1, bad.element.0).seconds * 1000))
                    } else if b.hiddenCount > 0 {
                        fail("\(videoLabel): " + tr("deleted footage remains hidden in the file (\(b.hiddenCount) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(b.hiddenCount)프레임)"))
                    } else {
                        let stats = try await QualityVerifier.psnr(source: src, sourceRange: tail, output: outAsset, outputRange: outTail)
                        let text = "\(videoLabel): " + String(format: tr(
                            "last %.2f s re-encoded so no later frame stays in the file: %d frames, display times exact, PSNR avg %.1f dB (min %.1f dB)",
                            "뒤 장면이 파일에 남지 않도록 마지막 %.2f초를 재인코딩함: %d프레임, 표시 시각 정확, PSNR 평균 %.1f dB (최저 %.1f dB)"),
                            tail.duration.seconds, stats.frames, stats.averagePSNR, stats.minimumPSNR)
                        if QualityVerifier.passes(stats) { note(text) } else { fail(text + " — " + tr("below the quality floor", "화질 기준 미달")) }
                    }
                }

                // Privacy: reading the whole segment from its first frame must yield no hidden lead-in frames.
                // A cut that begins at the very first frame has no deleted footage before it; whatever the file
                // itself stores ahead of the first picture (B-frame delay) belongs to the original.
                let atStart = grids[segment.source]?.times.first.map { CMTimeCompare(segment.range.start, $0) <= 0 } ?? false
                if options.privacyCut && !item.renderAll && !atStart {
                    if item.privacyUnavailable {
                        note(videoLabel + ": " + tr("privacy cut not applied (the frames are stored out of order, or the re-encode could not match the original quality); footage before the cut may stay hidden in the file", "프라이버시 컷을 적용하지 못했습니다 (프레임이 순서대로 저장되지 않았거나 원본 화질로 재인코딩하지 못함). 컷 앞 장면이 파일에 숨은 채 남을 수 있습니다"))
                    } else {
                        let hidden = try await hiddenFrameCount(asset: outAsset, track: ov, range: outRange)
                        if hidden > 0 {
                            fail(videoLabel + ": " + tr("deleted footage remains hidden in the file (\(hidden) frames)", "지운 장면이 파일에 숨은 채 남아 있습니다 (\(hidden)프레임)"))
                        }
                    }
                }
            } else {
                fail("\(label) \(tr("video: no video track", "영상 트랙 없음"))")
            }

            return results
        }

        @Sendable func audioChecks(_ i: Int) async throws -> [VerifyFinding] {
            try Task.checkCancellation()
            let segment = plan.segments[i]
            var results: [VerifyFinding] = []
            func ok(_ text: String) { results.append(VerifyFinding(.ok, text, segment: i)) }
            func note(_ text: String) { results.append(VerifyFinding(.note, text, segment: i)) }
            func fail(_ text: String) { results.append(VerifyFinding(.failure, text, segment: i)) }
            let src = try await sources.asset(for: segment.source)
            let outRange = CMTimeRange(start: starts[i], duration: segment.duration)
            let label = String(format: tr("Segment %d (%.4f–%.4f s)", "구간 %d (%.4f~%.4f초)"), i + 1, segment.start.seconds, segment.end.seconds)

            // Audio
            if !audible[i] {
                if segment.source.id.hasPrefix(ClipRef.imagePrefix), let track = outAudio.first {
                    if try await hasSilentSamples(asset: outAsset, track: track, range: outRange) {
                        ok(label + tr(" • Photo scene is silent.", " • 사진·지도 장면의 무음을 확인했어요."))
                    } else {
                        fail(label + tr(" • Could not verify silence in the photo scene.", " • 사진·지도 장면의 무음을 확인하지 못했어요."))
                    }
                }
                return results
            }
            let srcAudio = try await src.loadTracks(withMediaType: .audio)
            if srcAudio.count != outAudio.count {
                // A join gives the output the reference clip's tracks: another clip's extra tracks (spatial sound) are dropped, and a
                // clip without one leaves a silent gap on it, so a different count is by design there (the notes say so).
                if originals.count > 1 {
                    note("\(label) \(tr("audio track count differs (this clip \(srcAudio.count), the output \(outAudio.count)); the output follows the first clip's tracks", "오디오 트랙 수가 다릅니다 (이 영상 \(srcAudio.count)개, 출력 \(outAudio.count)개). 출력은 첫 영상의 트랙을 따릅니다"))")
                } else {
                    fail("\(label) \(tr("audio track count mismatch", "오디오 트랙 수 불일치")) \(srcAudio.count)/\(outAudio.count)")
                }
            }
            let rendered = resolved[i].renderAll || resolved[i].renderAudio
            for (n, pair) in zip(srcAudio, outAudio).enumerated() {
                let name = "\(label) \(tr("audio", "오디오")) \(n + 1)"
                if rendered {
                    // Only the first audio track is re-encoded; the others are not carried for this segment.
                    guard n == 0 else { continue }
                    switch try await checkRenderedAudio(src: src, srcTrack: pair.0, out: outAsset, outTrack: pair.1, segment: segment, outRange: outRange) {
                    case .checked(let level, let lag, let delta):
                        var text = name + ": " + String(format: tr("re-encoded sound: length %+.2f ms", "재인코딩한 소리: 길이 %+.2fms"), delta * 1000)
                        if level.isNaN { text += tr(", too quiet to compare level and alignment", ", 소리가 너무 작아 크기와 정렬은 비교하지 않았습니다") }
                        else { text += String(format: tr(", level %+.2f dB vs. the set volume", ", 설정 볼륨 대비 %+.2f dB"), level) }
                        if let lag { text += tr(", alignment \(lag) samples", ", 정렬 오차 \(lag)샘플") }
                        note(text)
                    case .failed(let why):
                        fail("\(name): \(tr("mismatch", "불일치")) — \(why)")
                    case .notDecodable:
                        note(name + tr(": this sound can't be decoded, so the re-encoded cut has no sound", ": 디코딩할 수 없는 소리라 재인코딩한 컷에는 소리가 없습니다"))
                    }
                    continue
                }
                // AAC frames overlap, so the first frame after a join and the last one before it decode with the neighbour's
                // samples: for compressed sound those two frames of a segment are only held to a bound, not compared exactly.
                let audioFormat = try await pair.0.load(.formatDescriptions).first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mFormatID }
                let lossy = audioFormat.map { $0 != kAudioFormatLinearPCM } ?? false
                let joinBefore = segment.prerendered || (i > 0 && lossy), joinAfter = segment.prerendered || (i < plan.segments.count - 1 && lossy)
                switch try await comparePCM(src: src, srcTrack: pair.0, srcRange: segment.range, out: outAsset, outTrack: pair.1, outRange: outRange,
                                            skipHead: joinBefore ? 1100 : 0, skipTail: joinAfter ? 1100 : 0) {
                case .match(let samples, let maxDiff, let shift):
                    let text = String(format: tr("%@: decoded PCM, %d samples match (max error %.1e)", "%@: 디코딩 PCM %d샘플 일치 (최대 오차 %.1e)"), name, samples, maxDiff)
                    if shift != 0 {
                        note(text + String(format: tr(" · constant offset of %.2f ms from the original (the output stores positions in 1/600 s; it does not grow)", " · 원본과 %.2fms 일정한 차이 (출력 파일은 1/600초 단위로 위치를 저장하며, 시간이 지나도 커지지 않습니다)"), shift * 1000))
                    } else { ok(text) }
                case .mismatch(let why):
                    fail("\(name): \(tr("mismatch", "불일치")) — \(why)")
                case .notDecodable:
                    let a = try await packetHashes(asset: src, track: pair.0, range: segment.range)
                    let b = try await packetHashes(asset: outAsset, track: pair.1, range: outRange)
                    if a == b {
                        note(name + tr(": can't be decoded to PCM, so its \(a.count) packets were compared byte for byte", ": PCM으로 디코딩할 수 없는 형식이라 패킷 \(a.count)개를 바이트 단위로 비교했습니다"))
                    } else {
                        fail(name + tr(": packets differ (\(a.count)/\(b.count))", ": 패킷이 다릅니다 (\(a.count)/\(b.count))"))
                    }
                }
            }
            return results
        }

        @Sendable func check(_ i: Int) async throws -> [VerifyFinding] {
            // PCM and video have independent readers. Always collect both in the
            // same order, including when the first comparison reports a mismatch.
            if pipeline {
                async let audio = audioChecks(i)
                let video = try await videoChecks(i)
                return try await video + audio
            }
            let video = try await videoChecks(i)
            return try await video + audioChecks(i)
        }

        if workers == 1 {
            for i in 0..<count {
                findings += try await check(i)
                progress(Double(i + 1) / Double(count))
            }
        } else {
            // Only the parent publishes progress and assembles the ordered report.
            var ordered = Array(repeating: [VerifyFinding](), count: count)
            try await withThrowingTaskGroup(of: (Int, [VerifyFinding]).self) { group in
                for i in 0..<workers { group.addTask { (i, try await check(i)) } }
                var completed = 0
                while let (index, result) = try await group.next() {
                    try Task.checkCancellation()
                    ordered[index] = result
                    completed += 1
                    progress(Double(completed) / Double(count))
                    let next = workers + completed - 1
                    if next < count { group.addTask { (next, try await check(next)) } }
                }
            }
            findings += ordered.joined()
        }
        try Task.checkCancellation()
        return VerifyReport(findings: findings)
    }

    private struct SoundWindow {
        let present: CMTimeRange?

        init(_ asset: AVAsset) async throws {
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                present = nil
                return
            }
            let edits = try await track.load(.segments)
            if let first = edits.first(where: { !$0.isEmpty }), let last = edits.last(where: { !$0.isEmpty }) {
                present = CMTimeRange(start: first.timeMapping.target.start, end: last.timeMapping.target.end)
            } else {
                present = try await track.load(.timeRange)
            }
        }

        func overlaps(_ range: CMTimeRange) -> Bool {
            guard let present else { return false }
            let overlap = range.intersection(present)
            return !overlap.isEmpty && CMTimeCompare(overlap.duration, CMTime(value: 1, timescale: 1000)) > 0
        }
    }

    // MARK: - Track inventory

    /// Reports tracks the output does not carry (or carries in a different form) compared with the reference source.
    private static func inventory(
        plan: EditPlan, reference: SourceRef?, sources: SourceAssets, output: AVURLAsset, soundExpected: Bool,
        ok: (String) -> Void, note: (String) -> Void, fail: (String) -> Void
    ) async throws {
        guard let first = reference ?? plan.sources.first else { return }
        let src = try await sources.asset(for: first)
        for (type, name) in [(AVMediaType.video, tr("video", "영상")), (.audio, tr("audio", "오디오")), (.metadata, tr("metadata", "메타데이터"))] {
            if type == .audio, !soundExpected {
                let b = try await output.loadTracks(withMediaType: .audio).count
                if b == 0 { note(tr("The original has no sound in the kept part, so the result has none either.", "남긴 구간에는 원본에 소리가 없어 결과에도 소리가 없습니다.")); continue }
            }
            let a = try await src.loadTracks(withMediaType: type).count
            let b = try await output.loadTracks(withMediaType: type).count
            if a != b {
                let text = tr("\(name) tracks: source has \(a), output has \(b)", "\(name) 트랙: 원본 \(a)개, 결과 \(b)개")
                if type == .metadata { note(text) } else { fail(text) }
            }
        }
        // More than one video sample description means the file mixes encoder settings in one track.
        if let video = try await output.loadTracks(withMediaType: .video).first {
            let count = try await video.load(.formatDescriptions).count
            if count > 1 { note(tr("The video track has \(count) sample descriptions (mixed encoder settings).", "영상 트랙에 샘플 설명이 \(count)개 있습니다 (인코더 설정이 섞임).")) }
        }
    }

    // MARK: - Video

    struct Frame: Equatable {
        var hash: Data
        var time: CMTime   // movie-timeline time relative to the segment start
    }

    struct VideoRead {
        var shown: [Frame]
        var hiddenHashes: [Data]
    }

    static func videoFrames(
        asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, origin: CMTime, mapping: MediaEditIndex?, startSlack: Double = 0
    ) async throws -> VideoRead {
        try await scanVideo(asset, track, range, origin, mapping, startSlack,
                            references: false, initial: VideoRead(shown: [], hiddenHashes: [])) { result, sample, time in
            guard let block = CMSampleBufferGetDataBuffer(sample) else { throw CoreError(readFailure) }
            let digest = try hash(of: block)
            if let time { result.shown.append(Frame(hash: digest, time: time)) }
            else { result.hiddenHashes.append(digest) }
        }
    }

    // A rendered frame is checked against its expected time and decoded picture.
    // Keep this type separate: it cannot be passed to byte-for-byte copy verification.
    struct VideoTiming: Sendable {
        var shown: [CMTime] = []
        var hiddenCount = 0
    }

    static func videoTiming(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange,
                            origin: CMTime, mapping: MediaEditIndex?, startSlack: Double = 0) async throws -> VideoTiming {
        // File-backed renders have already been decoded for quality checks or
        // will be decoded next. Read only timing and flags on this pass.
        func read(references: Bool) async throws -> VideoTiming {
            try await scanVideo(asset, track, range, origin, mapping, startSlack,
                                references: references, initial: VideoTiming()) { result, _, time in
                if let time { result.shown.append(time) }
                else { result.hiddenCount += 1 }
            }
        }
        if let url = (asset as? AVURLAsset)?.url, url.isFileURL {
            do {
                let times = try await read(references: true)
                if !times.shown.isEmpty { return times }
            } catch {
                try Task.checkCancellation()
            }
        }
        return try await read(references: false)
    }

    // A compressed sample's first attachment describes display eligibility.
    // Avoid copying all keys into Swift dictionaries on every frame.
    private static func isDecodeOnly(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
              let first = (attachments as NSArray).firstObject as? NSDictionary else { return false }
        return first[kCMSampleAttachmentKey_DoNotDisplay] as? Bool ?? false
    }

    private static func scanVideo<Result: Sendable>(
        _ asset: AVAsset, _ track: AVAssetTrack, _ range: CMTimeRange, _ origin: CMTime,
        _ mapping: MediaEditIndex?, _ startSlack: Double, references: Bool, initial: Result,
        record: @escaping @Sendable (inout Result, CMSampleBuffer, CMTime?) throws -> Void
    ) async throws -> Result {
        try await readChecked {
            let reader = try AVAssetReader(asset: asset)
            // `startSlack`: a render placed in the file starts a movie tick or so before its first picture (times are stored in 1/600 s);
            // asking the reader for that sliver would make it decode from the previous cut's keyframe and report its frames as hidden
            reader.timeRange = startSlack > 0 ? CMTimeRange(start: CMTimeAdd(range.start, CMTime(seconds: startSlack, preferredTimescale: 90000)), end: range.end) : range
            let output: AVAssetReaderOutput
            if references {
                output = AVAssetReaderSampleReferenceOutput(track: track)
            } else {
                output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                output.alwaysCopiesSampleData = false
            }
            guard reader.canAdd(output) else { throw CoreError(readFailure) }
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(readFailure) }

            var result = initial
            let limit = CMTimeSubtract(range.duration, CMTime(seconds: 0.001, preferredTimescale: 90000))
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                let count = CMSampleBufferGetNumSamples(sample)
                guard count > 0 else { continue }
                if references && count != 1 { throw CoreError(readFailure) }
                if isDecodeOnly(sample) { try record(&result, sample, nil); continue }

                var t = CMSampleBufferGetPresentationTimeStamp(sample)
                if let mapping { // map media time -> movie time through the edit list
                    guard let mapped = mapping.movieTime(t) else { continue }
                    t = mapped
                }
                // a picture that starts at the very end of the range belongs to the next part (the reader can hand it over here)
                let relative = CMTimeSubtract(t, origin)
                if CMTimeCompare(relative, limit) >= 0 { continue }
                try record(&result, sample, relative)
            }
            if reader.status == .failed { throw reader.error ?? CoreError(readFailure) }
            return result
        }
    }

    /// Number of frames the reader must supply only for decoding (flagged DoNotDisplay) when reading `range`.
    static func hiddenFrameCount(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) async throws -> Int {
        try await readChecked {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(readFailure) }
            var hidden = 0
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                if isDecodeOnly(sample) { hidden += 1 }
            }
            if reader.status == .failed { throw reader.error ?? CoreError(readFailure) }
            return hidden
        }
    }

    private static var readFailure: String { tr("Couldn't read the video for verification.", "검증용 읽기에 실패했습니다.") }

    /// SHA-256 of one sample buffer's payload, streamed so a large frame is never copied whole.
    static func hash(of block: CMBlockBuffer) throws -> Data {
        var hasher = SHA256()
        try updatePayload(&hasher, block: block, offset: 0, length: CMBlockBufferGetDataLength(block))
        return Data(hasher.finalize())
    }

    /// Hash a whole sample or a packet within it, without allocating a frame-sized copy.
    static func updatePayload(_ hasher: inout SHA256, block: CMBlockBuffer, offset: Int, length: Int) throws {
        let total = CMBlockBufferGetDataLength(block)
        guard offset >= 0, offset <= total, length >= 0, length <= total - offset else { throw CoreError(readFailure) }
        guard length > 0 else { return }
        if CMBlockBufferIsRangeContiguous(block, atOffset: offset, length: length) {
            var base: UnsafeMutablePointer<Int8>?
            if CMBlockBufferGetDataPointer(block, atOffset: offset, lengthAtOffsetOut: nil,
                                           totalLengthOut: nil, dataPointerOut: &base) == kCMBlockBufferNoErr, let base {
                withExtendedLifetime(block) {
                    hasher.update(bufferPointer: UnsafeRawBufferPointer(start: base, count: length))
                }
                return
            }
        }
        var copied = 0
        var chunk = Data(count: min(length, 1 << 20))
        while copied < length {
            let n = min(chunk.count, length - copied)
            let status = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: offset + copied, dataLength: n, destination: $0.baseAddress!) }
            guard status == kCMBlockBufferNoErr else { throw CoreError(tr("Couldn't read sample data.", "샘플 데이터를 읽지 못했습니다.")) }
            hasher.update(data: chunk.prefix(n))
            copied += n
        }
    }

    /// `tolerance`: how far a display time may differ (one movie tick: the file stores times in whole ticks).
    static func compareVideo(_ a: VideoRead, _ b: VideoRead, tolerance: Double = 0) -> String? {
        guard a.shown.count == b.shown.count else { return tr("shown frame count \(a.shown.count)/\(b.shown.count)", "보이는 프레임 수 \(a.shown.count)/\(b.shown.count)") }
        for (i, (x, y)) in zip(a.shown, b.shown).enumerated() {
            if x.hash != y.hash { return tr("frame \(i) data differs", "\(i)번째 프레임 데이터가 다름") }
            if abs(CMTimeSubtract(y.time, x.time).seconds) > tolerance {
                return String(format: tr("frame %d display time is off by %+.4f ms", "%d번째 프레임 표시 시각이 %+.4fms 어긋남"), i, CMTimeSubtract(y.time, x.time).seconds * 1000)
            }
        }
        guard a.hiddenHashes == b.hiddenHashes else {
            return tr("hidden lead-in frames differ (\(a.hiddenHashes.count)/\(b.hiddenHashes.count))", "숨김 선행 프레임이 다름 (\(a.hiddenHashes.count)/\(b.hiddenHashes.count)개)")
        }
        return nil
    }

    // MARK: - Audio

    enum PCMResult {
        /// `shift`: constant offset of the output against the source in seconds (0 = sample exact).
        case match(samples: Int, maxDiff: Float, shift: Double)
        case mismatch(String)
        case notDecodable
    }

    // Only byte-identical spans can bypass floating-point subtraction.
    // Even one differing bit uses the original tolerance and peak-error rules.
    private static func identicalPCM(_ x: [Float], _ y: [Float], _ range: Range<Int>) -> Bool {
        guard !range.isEmpty else { return true }
        return x.withUnsafeBufferPointer { a in
            y.withUnsafeBufferPointer { b in
                memcmp(a.baseAddress! + range.lowerBound, b.baseAddress! + range.lowerBound,
                       range.count * MemoryLayout<Float>.stride) == 0
            }
        }
    }

    // The score is a maximum. A shift can never recover once its error reaches
    // the best score. Keep the original 0, -1, +1, ... order and first-wins ties.
    static func alignment(_ a: [Float], _ b: [Float], channels: Int, maxShift: Int,
                          probe: Int, skipSamples: Int, tailFrom: Int) -> (Int, Float) {
        var bestShift = 0, best = Float.greatestFiniteMagnitude
        for trial in 0...(2 * maxShift) {
            let shift = trial.isMultiple(of: 2) ? trial / 2 : -(trial / 2 + 1)
            let offA = max(-shift, 0) * channels, offB = max(shift, 0) * channels
            let n = min(a.count - offA, b.count - offB, probe)
            guard n > 0 else { continue }
            var error: Float = 0
            let end = min(n, tailFrom)
            if skipSamples < end {
                if shift == 0 && identicalPCM(a, b, skipSamples..<end) { return (0, 0) }
                for k in skipSamples..<end {
                    let delta = abs(a[offA + k] - b[offB + k])
                    if delta > error { error = delta }
                    if error >= best { break }
                }
            }
            if error < best { best = error; bestShift = shift }
            if best == 0 || (shift == 0 && best <= pcmTolerance) { break }
        }
        return (bestShift, best)
    }

    /// Decodes both sides to float PCM and compares them in chunks, so memory stays flat for long clips.
    static func comparePCM(
        src: AVAsset, srcTrack: AVAssetTrack, srcRange: CMTimeRange,
        out: AVAsset, outTrack: AVAssetTrack, outRange: CMTimeRange,
        skipHead: Int = 0, skipTail: Int = 0
    ) async throws -> PCMResult {
        guard let format = try await srcTrack.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return .notDecodable }
        let channels = max(Int(asbd.mChannelsPerFrame), 1)
        let asbdRate = asbd.mSampleRate
        let settings = pcmSettings(sampleRate: asbd.mSampleRate, channels: channels)
        // `skipHead` sample frames at the start are not compared: AAC frames overlap, so the first frame after a join of
        // packets from another file (a rendered dissolve) decodes with the neighbour's tail, not with its own priming.
        let skipSamples = skipHead * channels
        // the same at the end: the last frame decodes with the next packet's head (`skipTail` sample frames are not compared)
        let totalSamples = Int((outRange.duration.seconds * asbd.mSampleRate).rounded()) * channels
        let tailFrom = skipTail > 0 ? totalSamples - skipTail * channels : Int.max

        return try await readChecked { () -> PCMResult in
            guard let a = PCMStream(asset: src, track: srcTrack, range: srcRange, settings: settings),
                  let b = PCMStream(asset: out, track: outTrack, range: outRange, settings: settings) else { return .notDecodable }

            // A cut on a video-frame boundary can fall BETWEEN two audio samples (29.97 fps: 6.1061 s is
            // 293,092.8 samples at 48 kHz). The edit list stores whole samples, so the two readers may round
            // that position differently. That is a physical limit of any cut, not a defect: accept an
            // alignment difference of at most one sample frame (20.8 us) but always report it. Anything
            // larger is a real shift and fails. For 600-timescale iPhone footage cuts land on exact samples.
            // The output file stores positions in whole 1/600 s, so a source whose audio starts between two
            // ticks (for example 1.396 ms after the picture) can only be matched to within half a tick.
            let maxShift = Int((asbdRate / 1200).rounded(.up)) + 1
            // Two seconds: the very start of a clip is often silent, and a silent window matches every shift.
            let probe = Int(asbdRate * 2) * channels
            let headA = a.take(probe + (maxShift + 1) * channels), headB = b.take(probe + (maxShift + 1) * channels)
            let (bestShift, bestDiff) = alignment(headA, headB, channels: channels, maxShift: maxShift,
                                                  probe: probe, skipSamples: skipSamples, tailFrom: tailFrom)
            guard bestDiff <= pcmTolerance else {
                return .mismatch(String(format: tr("PCM is misaligned (max error %.2e)", "PCM가 어긋남 (최대 오차 %.2e)"), bestDiff))
            }
            // A winning shift was scanned to completion (only losing candidates
            // can exit early). Reuse that exact maximum for the probe interior.
            // AAC edges still have their own bound, even on sub-packet cuts.
            let offsetA = max(-bestShift, 0) * channels
            let offsetB = max(bestShift, 0) * channels
            var compared = min(headA.count - offsetA, headB.count - offsetB, probe)
            var maxDiff = bestDiff, boundaryDiff: Float = 0
            let leading = min(skipSamples, compared)
            for k in 0..<leading {
                boundaryDiff = max(boundaryDiff, abs(headA[offsetA + k] - headB[offsetB + k]))
            }
            for k in min(max(leading, tailFrom), compared)..<compared {
                boundaryDiff = max(boundaryDiff, abs(headA[offsetA + k] - headB[offsetB + k]))
            }
            // Preserve excess and unequal lengths for the original count check.
            a.pushFront(Array(headA.dropFirst(offsetA + compared)))
            b.pushFront(Array(headB.dropFirst(offsetB + compared)))
            debugLog("pcm: shift \(bestShift) samples, probe diff \(bestDiff)")
            let chunk = 48_000 * channels
            while true {
                try Task.checkCancellation()
                let x = a.take(chunk), y = b.take(chunk)
                if x.isEmpty && y.isEmpty { break }
                let n = min(x.count, y.count)
                let firstDifferenceCandidate = identicalPCM(x, y, 0..<n) ? n : 0
                for k in firstDifferenceCandidate..<n {
                    let d = abs(x[k] - y[k])
                    if compared + k < skipSamples || compared + k >= tailFrom { boundaryDiff = max(boundaryDiff, d); continue }
                    if d > pcmTolerance, maxDiff <= pcmTolerance { debugLog("pcm: first difference at frame \((compared + k) / channels) (diff \(d))") }
                    maxDiff = max(maxDiff, d)
                }
                compared += n
                // one side ended: whatever is left over may be at most one sample frame
                if x.count != y.count {
                    let leftover = abs(x.count - y.count) + (x.count > y.count ? a.remaining : b.remaining)
                    // start and end each snap to a whole 1/600 s in the output file
                    guard leftover <= (abs(bestShift) + Int(asbdRate / 600) + 2) * channels else { return .mismatch(tr("PCM sample count differs by \(leftover / channels) samples", "PCM 샘플 수가 \(leftover / channels)개 다름")) }
                    break
                }
            }
            guard maxDiff <= pcmTolerance else { return .mismatch(String(format: tr("PCM max error %.2e", "PCM 최대 오차 %.2e"), maxDiff)) }
            guard boundaryDiff <= 0.05 else { return .mismatch(String(format: tr("PCM differs at a join by %.2e", "PCM이 이음매에서 %.2e 어긋남"), boundaryDiff)) }
            return .match(samples: compared / channels, maxDiff: maxDiff, shift: Double(bestShift) / asbdRate)
        }
    }

    /// A silent edit list alone is insufficient for players that ignore empty edits. Require
    /// media across the scene and check the decoded interior outside AAC join transients.
    static func hasSilentSamples(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) async throws -> Bool {
        let edits = try await track.load(.segments)
        let covered = edits.filter { !$0.isEmpty }.reduce(0.0) { sum, edit in
            let overlap = edit.timeMapping.target.intersection(range)
            return sum + (overlap.isEmpty || !overlap.isValid ? 0 : overlap.duration.seconds)
        }
        guard covered + 0.002 >= range.duration.seconds else { return false }
        // Tiny trims may consist entirely of samples inside the audio packet at a join.
        if range.duration.seconds <= 0.14 { return true }
        let trim = CMTime(value: 60, timescale: 1000)
        let interior = CMTimeRange(start: range.start + trim, end: range.end - trim)
        let settings = try await Renderer.audioSettings(for: track).0
        guard let rate = settings[AVSampleRateKey] as? Double, let channels = settings[AVNumberOfChannelsKey] as? Int,
              let reader = PCMStream(asset: asset, track: track, range: interior, settings: settings) else { return false }
        var count = 0
        while true {
            try Task.checkCancellation()
            let chunk = reader.take(8192)
            if chunk.isEmpty { break }
            guard chunk.allSatisfy({ abs($0) <= 0.001 }) else { return false }
            count += chunk.count
        }
        return Double(count) >= (interior.duration.seconds - 0.002) * rate * Double(channels)
    }

    static func pcmSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
         AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    }

    /// Pulls decoded float samples out of a reader a chunk at a time.
    /// Decoded sound as interleaved float samples, at the rate and channel count `settings` ask for.
    ///
    /// The reader only decodes (at the track's own rate); a different rate is made here by one `AVAudioConverter` that runs
    /// over the whole stream. `AVAssetReaderTrackOutput`'s own rate conversion is not sample accurate on iOS: on the iPhone 11
    /// Pro (iOS 27.2) a 48 kHz tone read at 8 kHz came in buffers of 682, 171, 342… frames, jumped 0.9 ms at 0.08 s, drifted
    /// after that and ended 15 frames long, and music over an 8 kHz video was then refused by the mix check (2026-12-01).
    final class PCMStream {
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private var pending: [Float] = []
        private var finished = false
        private let channels: Int
        private let targetRate: Double
        private var nativeFirst: CMSampleBuffer?
        private var converter: AVAudioConverter?
        private var inFormat: AVAudioFormat?
        private var outFormat: AVAudioFormat?
        private var sourceEnded = false

        init?(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, settings: [String: Any]) {
            guard let reader = try? AVAssetReader(asset: asset) else { return nil }
            reader.timeRange = range
            var native = settings
            native.removeValue(forKey: AVSampleRateKey)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: native)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
            self.reader = reader
            self.output = output
            self.channels = settings[AVNumberOfChannelsKey] as? Int ?? 2
            self.targetRate = settings[AVSampleRateKey] as? Double ?? 0
            // the first buffer tells the track's own rate; a converter is made only when it differs from the one asked for
            nativeFirst = output.copyNextSampleBuffer()
            guard targetRate > 0, let first = nativeFirst, let description = CMSampleBufferGetFormatDescription(first),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee, asbd.mSampleRate != targetRate,
                  let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: asbd.mSampleRate, channels: AVAudioChannelCount(channels), interleaved: true),
                  let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: AVAudioChannelCount(channels), interleaved: true),
                  let converter = AVAudioConverter(from: from, to: to) else { return }
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            self.converter = converter
            self.inFormat = from
            self.outFormat = to
        }

        var remaining: Int { pending.count }

        func pushFront(_ samples: [Float]) { pending.insert(contentsOf: samples, at: 0) }

        /// The next decoded buffer at the track's own rate, nil at the end.
        private func nextNative() -> [Float]? {
            let sample: CMSampleBuffer?
            if let first = nativeFirst { sample = first; nativeFirst = nil } else { sample = output.copyNextSampleBuffer() }
            guard let sample, let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
            let length = CMBlockBufferGetDataLength(block)
            let stride = MemoryLayout<Float>.stride
            guard length > 0, length.isMultiple(of: stride), channels > 0, (length / stride).isMultiple(of: channels) else { return nil }
            var chunk = [Float](repeating: 0, count: length / stride)
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk) == kCMBlockBufferNoErr else { return nil }
            return chunk
        }

        /// Up to `count` samples (fewer only when the stream ends).
        func take(_ count: Int) -> [Float] {
            while pending.count < count, !finished {
                if let converter, let inFormat, let outFormat {
                    guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 4096) else { finished = true; break }
                    var error: NSError?
                    let status = converter.convert(to: out, error: &error) { _, inputStatus in
                        guard !self.sourceEnded, let chunk = self.nextNative(), !chunk.isEmpty,
                              let buffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(chunk.count / self.channels)) else {
                            self.sourceEnded = true
                            inputStatus.pointee = .endOfStream
                            return nil
                        }
                        buffer.frameLength = AVAudioFrameCount(chunk.count / self.channels)
                        chunk.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: chunk.count) }
                        inputStatus.pointee = .haveData
                        return buffer
                    }
                    let n = Int(out.frameLength) * channels
                    if n > 0 { pending.append(contentsOf: UnsafeBufferPointer(start: out.floatChannelData![0], count: n)) }
                    if status == .error || status == .endOfStream || (n == 0 && sourceEnded) { finished = true }
                } else {
                    guard let chunk = nextNative() else { finished = true; break }
                    pending.append(contentsOf: chunk)
                }
            }
            let n = min(count, pending.count)
            let head = Array(pending.prefix(n))
            pending.removeFirst(n)
            return head
        }
    }

    /// Per-packet payload hashes of the packets overlapping `range`, for formats that cannot be decoded to PCM.
    static func packetHashes(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) async throws -> [Data] {
        try await readChecked {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CoreError(readFailure) }
            var result: [Data] = []
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                let n = CMSampleBufferGetNumSamples(sample)
                guard n > 0, let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                var sizes = [Int](repeating: 0, count: n)
                var needed = 0
                if CMSampleBufferGetSampleSizeArray(sample, entryCount: n, arrayToFill: &sizes, entriesNeededOut: &needed) != noErr || needed != n {
                    guard length.isMultiple(of: n) else { throw CoreError(readFailure) }
                    sizes = [Int](repeating: length / n, count: n)
                }
                var offset = 0
                for size in sizes {
                    var hasher = SHA256()
                    try updatePayload(&hasher, block: block, offset: offset, length: size)
                    result.append(Data(hasher.finalize()))
                    offset += size
                }
                guard offset == length else { throw CoreError(readFailure) }
            }
            if reader.status == .failed { throw reader.error ?? CoreError(readFailure) }
            return result
        }
    }
}
