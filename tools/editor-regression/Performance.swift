// Only appended to the isolated QA copy of EditorModel+Debug.swift.
@MainActor private final class EditMeter: NSObject {
    private var link: CADisplayLink?
    private var last = 0.0
    private var gaps: [Double] = []
    private var peak = 0.0
    private var initial = 0.0
    private var samples = 0
    private var frameOutput: AVPlayerItemVideoOutput?
    private weak var item: AVPlayerItem?
    private var frameTimes = [Double]()

    // Optional separate run. Pulling video buffers adds work, so keep this
    // outside the baseline footprint and display callback comparison.
    func watchFrames(_ item: AVPlayerItem?) {
        guard let item, CommandLine.arguments.contains("-watch-frames") else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        self.item = item
        frameOutput = output
    }

    func endWatch(_ current: AVPlayerItem?) -> String? {
        guard let output = frameOutput else { return nil }
        defer {
            item?.remove(output)
            frameOutput = nil
        }
        guard let item, item === current, let first = frameTimes.first,
              let lastFrame = frameTimes.last, lastFrame - first >= 1 else { return "INVALID video probe" }
        let steps = zip(frameTimes, frameTimes.dropFirst()).map { Int((($1 - $0) * 24).rounded()) }
        let holes = steps.reduce(0) { $0 + max(0, $1 - 1) }
        return String(format: "video24 samples=%d span=%.4f missed=%d backwards=%d", frameTimes.count,
                      lastFrame - first, holes, steps.filter { $0 < 0 }.count)
    }

    private func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1048576 : 0
    }

    func start() {
        initial = footprint()
        peak = initial
        last = CACurrentMediaTime()
        let display = CADisplayLink(target: self, selector: #selector(tick))
        display.add(to: .main, forMode: .common)
        link = display
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        if samples > 0 { gaps.append((now - last) * 1000) }
        last = now
        if samples.isMultiple(of: 4) { peak = max(peak, footprint()) }
        samples += 1
        if let output = frameOutput {
            let t = output.itemTime(forHostTime: now)
            var pts = CMTime.invalid
            if t.isNumeric, output.hasNewPixelBuffer(forItemTime: t),
               output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &pts) != nil,
               pts.isNumeric, pts.seconds != frameTimes.last {
                frameTimes.append(pts.seconds)
            }
        }
    }

    func finish(_ name: String, _ times: [Double]) -> String {
        link?.invalidate()
        link = nil
        let sorted = gaps.sorted(), end = footprint()
        guard !sorted.isEmpty, initial > 0, end > 0 else { return "INVALID" }
        return String(format: "%@ MiB=%.1f/%.1f/%.1f n=%d p95=%.1f max=%.1f over34=%d actionMax=%.1f thermal=%d",
                      name, initial, max(peak,end), end, sorted.count, sorted[Int(Double(sorted.count-1)*0.95)],
                      sorted.last!, sorted.filter(EditorSignalChecks.slow).count, times.max() ?? 0,
                      ProcessInfo.processInfo.thermalState.rawValue)
    }
}

extension EditorModel {
    func runCutProbe() async {
        let original = project.cuts
        guard original.count == 6 else { lastSaid = "INVALID sample count"; return }
        let uhd = project.clips.allSatisfy { $0.pixelWidth == 3840 && $0.pixelHeight == 2160 }
        let longer = CommandLine.arguments.contains("-long-cut-probe")
        var rows = [uhd ? "UHD" : "standard"]
        if CommandLine.arguments.contains("-require-uhd") && !uhd { rows.append("INVALID input") }
        func wait(_ ms:Int) async { try? await Task.sleep(for:.milliseconds(ms)) }
        await wait(950)
        let counts = longer ? [30,120] + Array(repeating: 300, count: 6) : [30,120,300]
        for count in counts {
            if ProcessInfo.processInfo.thermalState.rawValue >= 2 {
                lastSaid = "CUTPROBE INVALID thermal " + rows.joined(separator:" | ")
                writeProbeReport(lastSaid)
                return
            }
            let pieces: [Cut] = (0..<count).map { index in
                var item = original[index % original.count]
                item.id = UUID()
                let frame = Int64((index / 6) % 4 * 24)
                item.start = RationalTime(value:frame,timescale:24)
                item.end = RationalTime(value:frame+24,timescale:24)
                return item
            }
            perform { $0.cuts = pieces }
            await wait(1300)
            for phase in ["seek","edit","play"] {
                let meter = EditMeter()
                meter.start()
                await wait(150)
                var times = [Double]()
                if phase == "play" {
                    let t = CACurrentMediaTime()
                    play()
                    times.append((CACurrentMediaTime()-t)*1000)
                    if uhd { meter.watchFrames(player.currentItem) }
                    await wait(2600)
                    if let measured = meter.endWatch(player.currentItem) { rows.append(measured) }
                    let played = player.currentTime().seconds
                    pause()
                    if !played.isFinite || played < 0.5 { rows.append("INVALID playback") }
                } else {
                    let loops = phase == "seek" ? 60 : 10
                    for i in 0..<loops {
                        let t = CACurrentMediaTime()
                        if phase == "seek" {
                            scrub(to:CMTime(value:Int64(12+i*3),timescale:24))
                        } else if i.isMultiple(of:2) {
                            perform { try $0.setDeleted(true,cutID:pieces[i+1].id) }
                        } else { undo() }
                        times.append((CACurrentMediaTime()-t)*1000)
                        await wait(phase == "seek" ? 17 : 140)
                        if phase == "edit", CommandLine.arguments.contains("-watch-frames"), i >= loops - 2 {
                            if editDuration != project.keptDuration || editTime != project.keptTime(forTimeline: time)
                                || baseTimelineDuration != project.timelineDuration { rows.append("INVALID clock") }
                        }
                    }
                    if project.cuts != pieces { rows.append("INVALID cuts") }
                }
                await wait(320)
                rows.append(meter.finish("\(count)-\(phase)", times))
                if phase == "seek" {
                    let delta = abs(player.currentTime().seconds - time.seconds)
                    rows.append(String(format:"settle_ms=%.2f", delta * 1000))
                }
            }
        }
        // Exercise playback with a hole, then restore and verify that the
        // full item is actually back. Keep this outside the timed sections.
        let id = project.cuts[2].id
        scrub(to: CMTime(seconds: 1.5, preferredTimescale:600))
        perform { try $0.setDeleted(true, cutID:id) }
        let begin = CACurrentMediaTime()
        play()
        let playMS = (CACurrentMediaTime() - begin) * 1000
        await wait(1500)
        let shortDuration = player.currentItem?.asset.duration.seconds ?? -1
        let current = player.currentTime().seconds
        rows.append(String(format:"skipPlayer=%.3f timeline=%.3f", current, time.seconds))
        if !current.isFinite || current < 2 || !time.seconds.isFinite || time.seconds < 3 { rows.append("INVALID skip") }
        pause()
        undo()
        play()
        await wait(1500)
        let restoredDuration = player.currentItem?.asset.duration.seconds ?? -1
        pause()
        if abs(shortDuration - 299) > 0.01 || abs(restoredDuration - 300) > 0.01 {
            rows.append("INVALID duration")
        }
        rows.append("seconds=\(shortDuration)/\(restoredDuration)")
        rows.append(String(format:"playAfterDeleteMS=%.1f",playMS))
        await wait(1000)
        lastSaid = "CUTPROBE " + rows.joined(separator:" | ")
        writeProbeReport(lastSaid)
    }
}

@MainActor private func writeProbeReport(_ summary: String) {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: "-direct-probe"), index+1 < args.count,
          let token = UUID(uuidString: args[index+1]) else { return }
    let file = URL.documentsDirectory.appendingPathComponent(token.uuidString + ".txt")
    let report = "REVIEW5 " + reviewChecks() + "\n" + summary + "\n"
    try? report.write(to:file,atomically:true,encoding:.utf8)
}
