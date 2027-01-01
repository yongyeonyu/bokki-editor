// Appended only to the isolated QA app. Decode the synthetic frames created by MakeNumbered.swift.
private final class RateTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var lines = [String]()

    func record(_ line: String) {
        guard line.hasPrefix("round ") || line.hasPrefix("renderFull ") else { return }
        lock.withLock { lines.append(line) }
    }

    var summary: String { lock.withLock { lines.joined(separator: " / ") } }
}

@MainActor func runRateProbe() async -> String {
    var lines = [String]()
    let args = CommandLine.arguments
    if args.contains("-heat-only") {
        let state = "thermal=\(ProcessInfo.processInfo.thermalState.rawValue)"
        writeProbeReport(state)
        return state
    }
    let rates = args.contains("-rate120") ? [120] : args.contains("-rate240") ? [240] : [120, 240]
    for rate in rates {
        if ProcessInfo.processInfo.thermalState.rawValue >= 2 {
            lines.append("INVALID thermal before \(rate)")
            break
        }
        let meter = EditMeter()
        meter.start()
        let start = CACurrentMediaTime()
        do {
            let report = try await checkRateMovie(rate: rate, mp4: args.contains("-mp4"))
            lines.append(report)
        } catch {
            lines.append("INVALID \(rate) \(error.localizedDescription)")
        }
        lines.append(meter.finish("save\(rate)", [(CACurrentMediaTime() - start) * 1000]))
    }
    let result = "RATEQA " + lines.joined(separator: " | ")
    print(result)
    writeProbeReport(result)
    return result
}

private func checkRateMovie(rate: Int, mp4: Bool) async throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let input = Bundle.main.url(forResource: "numbered-\(rate)", withExtension: "mov") else {
        return "INVALID missing numbered input \(rate)"
    }
    let dest = dir.appendingPathComponent(mp4 ? "edited.mp4" : "edited.mov")
    // Offset the two shots in opposite directions without displacing the barcode
    // past the centre sampling points of its cells. This forces rendered joins.
    var left = SourceRef(url: input)
    left.adjust = ClipAdjust(offsetX: -0.005)
    var right = left
    right.adjust = ClipAdjust(offsetX: 0.005)
    func t(_ half: Int64) -> RationalTime { RationalTime(value: half, timescale: 2) }
    let plan = EditPlan(segments: [
        CutSegment(source: left, start: t(0), end: t(1)),
        CutSegment(source: right, start: t(2), end: t(3))
    ])
    let trace = RateTrace()
    let prior = CutExporter.perfTrace
    CutExporter.perfTrace = { trace.record($0) }
    defer { CutExporter.perfTrace = prior }
    let start = CACurrentMediaTime()
    let result = try await CutExporter.exportVerified(plan: plan, destination: dest,
        container: mp4 ? .mp4 : .mov, progress: { _ in }, verifyProgress: { _ in })
    let elapsed = CACurrentMediaTime() - start
    let asset = AVURLAsset(url: dest)
    guard let video = try await asset.loadTracks(withMediaType: .video).first,
          let audio = try await asset.loadTracks(withMediaType: .audio).first else {
        return "INVALID \(rate) missing track"
    }
    let (videoRange, size) = try await video.load(.timeRange, .naturalSize)
    let audioRange = try await audio.load(.timeRange)
    let skew = max(abs((videoRange.start - audioRange.start).seconds), abs((videoRange.end - audioRange.end).seconds))
    let decoded = try await ContentAnalyzer.analyze(dest)
    var bad = 0, worst = 0.0
    for (i, frame) in decoded.frames.enumerated() {
        let expected = i < rate / 2 ? i : i + rate / 2
        if frame.clip != 3 || frame.index != expected { bad += 1 }
        worst = max(worst, abs(frame.time - Double(i) / Double(rate)))
    }
    let bursts = decoded.bursts
    let sound = bursts.count == 2 && bursts[0].clip == 3 && bursts[0].burst == 0 &&
        bursts[1].clip == 3 && bursts[1].burst == 2 &&
        abs(bursts[0].time) <= 0.008 && abs(bursts[1].time - 0.5) <= 0.008
    let ok = result.report.ok && size == CGSize(width: 1920, height: 1080) &&
        EditorSignalChecks.numbered(rate: rate, frames: decoded.frames.count, wrong: bad,
                                    unreadable: decoded.undecodableFrames, pts: worst, skew: skew) &&
        abs(videoRange.duration.seconds - 1) <= 0.0001 && sound
    let tones = bursts.map { String(format: "%d.%d@%.4f", $0.clip, $0.burst, $0.time) }.joined(separator: ",")
    let summary = String(format: "%dfps %@ frames=%d wrong=%d unreadable=%d maxPTS_ms=%.4f AV_ms=%.4f saveVerify_s=%.3f",
                         rate, dest.pathExtension, decoded.frames.count, bad, decoded.undecodableFrames, worst * 1000, skew * 1000, elapsed)
    return (ok ? "pass " : "INVALID ") + summary + " tones=" + tones + " " + result.report.failures.joined(separator: " ") + " trace=[" + trace.summary + "]"
}
