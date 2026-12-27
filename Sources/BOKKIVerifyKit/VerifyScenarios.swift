import AVFoundation
import BOKKICore
import Foundation

/// Cuts, joins, volume and speed changes on `VerifyVideoMaker` clips, each checked two ways:
///  1. the engine's own `CutVerifier` (compares with the source), and
///  2. `ContentAnalyzer`, which reads frame numbers and tone bursts out of the result and checks that exactly the
///     expected frames are there at the expected times, and that every burst still starts when its frame is shown.
public enum VerifyScenarios {
    struct Part { var clip: String; var from: Int; var to: Int; var speed = 1.0; var volume = 1.0; var dissolve: Double? = nil }
    struct Scenario { var name: String; var parts: [Part]; var expectRefusal = false; var conform = false }

    static let specs = [
        VerifyVideoMaker.Spec(clip: 1, hevc: false, sampleRate: 44100, seconds: 12, name: "A1"),
        VerifyVideoMaker.Spec(clip: 2, hevc: false, sampleRate: 44100, seconds: 12, name: "A2"),
        VerifyVideoMaker.Spec(clip: 3, hevc: true, sampleRate: 48000, seconds: 12, name: "B"),
        VerifyVideoMaker.Spec(clip: 4, hevc: false, sampleRate: 48000, seconds: 12, name: "C", width: 640, height: 360, fps: 24),
    ]

    static let scenarios: [Scenario] = [
        .init(name: "A1 whole", parts: [.init(clip: "A1", from: 0, to: 360)]),
        .init(name: "A1 from start", parts: [.init(clip: "A1", from: 0, to: 180)]),
        .init(name: "A1 middle (mid-GOP both ends)", parts: [.init(clip: "A1", from: 100, to: 250)]),
        .init(name: "A1 tail", parts: [.init(clip: "A1", from: 200, to: 360)]),
        .init(name: "A1 delete middle", parts: [.init(clip: "A1", from: 0, to: 100), .init(clip: "A1", from: 200, to: 360)]),
        .init(name: "A1 three pieces", parts: [.init(clip: "A1", from: 10, to: 70), .init(clip: "A1", from: 130, to: 200), .init(clip: "A1", from: 260, to: 340)]),
        .init(name: "A1+A2 join", parts: [.init(clip: "A1", from: 30, to: 150), .init(clip: "A2", from: 60, to: 200)]),
        .init(name: "A2+A1 join, mid cuts", parts: [.init(clip: "A2", from: 7, to: 123), .init(clip: "A1", from: 211, to: 333)]),
        .init(name: "A1 volume 50%", parts: [.init(clip: "A1", from: 60, to: 240, volume: 0.5)]),
        .init(name: "A1 mute", parts: [.init(clip: "A1", from: 60, to: 240, volume: 0)]),
        .init(name: "A1 speed 2x", parts: [.init(clip: "A1", from: 30, to: 330, speed: 2)]),
        .init(name: "A1 speed 0.5x", parts: [.init(clip: "A1", from: 60, to: 180, speed: 0.5)]),
        .init(name: "A1 speed 1.5x", parts: [.init(clip: "A1", from: 15, to: 345, speed: 1.5)]),
        .init(name: "A1 speed 16x", parts: [.init(clip: "A1", from: 0, to: 360, speed: 16)]),
        .init(name: "A1 mixed copy+2x+volume", parts: [.init(clip: "A1", from: 0, to: 60), .init(clip: "A1", from: 90, to: 210, speed: 2), .init(clip: "A2", from: 240, to: 360, volume: 0.5)]),
        .init(name: "B whole", parts: [.init(clip: "B", from: 0, to: 360)]),
        .init(name: "B middle", parts: [.init(clip: "B", from: 97, to: 263)]),
        .init(name: "B delete middle", parts: [.init(clip: "B", from: 0, to: 120), .init(clip: "B", from: 240, to: 360)]),
        .init(name: "B speed 2x", parts: [.init(clip: "B", from: 0, to: 300, speed: 2)]),
        .init(name: "B volume 50%", parts: [.init(clip: "B", from: 40, to: 200, volume: 0.5)]),
        // clips of other size, frame rate, codec or sample rate are re-encoded to match the first clip
        .init(name: "A1+C conformed join (720p30 + 360p24)", parts: [.init(clip: "A1", from: 30, to: 150), .init(clip: "C", from: 24, to: 120)], conform: true),
        .init(name: "C+A1 conformed join (360p24 first)", parts: [.init(clip: "C", from: 12, to: 96), .init(clip: "A1", from: 40, to: 160)], conform: true),
        .init(name: "B+A1 conformed join (HEVC first)", parts: [.init(clip: "B", from: 30, to: 150), .init(clip: "A1", from: 40, to: 160)], conform: true),
        .init(name: "A1+A2+C conformed, with speed", parts: [.init(clip: "A1", from: 0, to: 60), .init(clip: "A2", from: 90, to: 210, speed: 2), .init(clip: "C", from: 12, to: 84, volume: 0.5)], conform: true),
        .init(name: "A1+B join (must be refused)", parts: [.init(clip: "A1", from: 0, to: 100), .init(clip: "B", from: 0, to: 100)], expectRefusal: true),
        // a cross-dissolve: only the overlap is re-encoded (a short rendered clip), the cuts around it stay exact copies
        .init(name: "A1+A2 dissolve 0.5 s", parts: [.init(clip: "A1", from: 30, to: 150, dissolve: 0.5), .init(clip: "A2", from: 60, to: 200)]),
        .init(name: "A1 split in two, dissolve 0.4 s at the split", parts: [.init(clip: "A1", from: 30, to: 150, dissolve: 0.4), .init(clip: "A1", from: 150, to: 300)]),
        .init(name: "A1 delete middle, dissolve 0.3 s over the gap", parts: [.init(clip: "A1", from: 0, to: 100, dissolve: 0.3), .init(clip: "A1", from: 200, to: 360)]),
        // a sped-up cut dissolves too: its window is rendered at its speed, on either side
        .init(name: "A1 at 2x, dissolve 0.5 s into A2", parts: [.init(clip: "A1", from: 30, to: 150, speed: 2, dissolve: 0.5), .init(clip: "A2", from: 60, to: 200)]),
        .init(name: "A1 into A2 at 2x, dissolve 0.5 s", parts: [.init(clip: "A1", from: 30, to: 150, dissolve: 0.5), .init(clip: "A2", from: 60, to: 200, speed: 2)]),
    ]

    public static func run(workDir: URL, only: String? = nil, keepOutputs: Bool = false, log: @escaping (String) -> Void) async -> (pass: Int, fail: Int) {
        // Original fixtures are shared. Outputs belong to this run alone, even for
        // overlapping runs in a user-selected directory or an earlier --keep run.
        let run = workDir.appendingPathComponent("results-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: run, withIntermediateDirectories: false)
        } catch {
            log(error.localizedDescription)
            return (0, 1)
        }
        if keepOutputs { log("Outputs: \(run.path)") }
        defer { if !keepOutputs { try? FileManager.default.removeItem(at: run) } }
        var urls: [String: URL] = [:]
        var baseline: [String: Double] = [:]   // per clip: burst onset minus the time its frame is shown, in the source itself
        for spec in specs {
            let url = workDir.appendingPathComponent("\(spec.name).mov")
            urls[spec.name] = url
            if !FileManager.default.fileExists(atPath: url.path) {
                do { try await VerifyVideoMaker.make(spec, to: url) } catch { log("FAIL could not create \(spec.name): \(error)"); return (0, 1) }
            }
            do {
                let result = try await ContentAnalyzer.analyze(url)
                let offsets = offsetsOfBursts(result)
                baseline[spec.name] = offsets.isEmpty ? 0 : offsets.reduce(0, +) / Double(offsets.count)
                let spread = (offsets.max() ?? 0) - (offsets.min() ?? 0)
                log(String(format: "source %@: %d frames, %d bursts, burst-vs-frame offset %.3f ms (spread %.3f ms)", spec.name, result.frames.count, result.bursts.count, (baseline[spec.name] ?? 0) * 1000, spread * 1000))
                if result.frames.count != spec.seconds * spec.fps || result.undecodableFrames > 0 { log("FAIL source \(spec.name) is not readable by the analyzer"); return (0, 1) }
            } catch { log("FAIL analyzing source \(spec.name): \(error)"); return (0, 1) }
        }

        var pass = 0, fail = 0
        for scenario in scenarios where only.map({ $0 != "controls" && scenario.name.localizedCaseInsensitiveContains($0) }) ?? true {
            let output = run.appendingPathComponent("out-\(scenario.name.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "_", options: .regularExpression)).mov")
            let problems = await check(scenario, urls: urls, baseline: baseline, output: output, log: log)
            if problems.isEmpty { pass += 1; log("PASS \(scenario.name)") } else { fail += 1; log("FAIL \(scenario.name)\n    " + problems.joined(separator: "\n    ")) }
        }
        // An empty stretch (gap) in the middle: black and silent, the cuts around it exact.
        if only == nil || "A1 gap".localizedCaseInsensitiveContains(only!) || only!.localizedCaseInsensitiveContains("gap") {
            let output = run.appendingPathComponent("out-A1_gap.mov")
            let problems = await checkGap(urls: urls, output: output, log: log)
            if problems.isEmpty { pass += 1; log("PASS A1 with a 1 s gap between two cuts") } else { fail += 1; log("FAIL A1 with a 1 s gap between two cuts\n    " + problems.joined(separator: "\n    ")) }
        }
        // An overlay (the second video track): the base stays exactly where it is, the overlay shows only in its window and place.
        // Burned-in subtitle: only the seconds the subtitle shows change, and only at the bottom of the picture.
        if only == nil || only!.localizedCaseInsensitiveContains("subtitle") {
            let output = run.appendingPathComponent("out-A1_subtitle.mov")
            let problems = await checkSubtitleBurn(urls: urls, output: output, log: log)
            if problems.isEmpty { pass += 1; log("PASS A1 with a burned-in subtitle (3 s to 5 s, bottom)") } else { fail += 1; log("FAIL A1 with a burned-in subtitle (3 s to 5 s, bottom)\n    " + problems.joined(separator: "\n    ")) }
        }
        if only == nil || only!.localizedCaseInsensitiveContains("overlay") {
            let output = run.appendingPathComponent("out-A1_overlay.mov")
            let problems = await checkOverlay(urls: urls, output: output, log: log)
            if problems.isEmpty { pass += 1; log("PASS A1 with an A2 overlay (3 s long, bottom right, from 3 s)") } else { fail += 1; log("FAIL A1 with an A2 overlay (3 s long, bottom right, from 3 s)\n    " + problems.joined(separator: "\n    ")) }
        }
        // Sound laid over the export (the audio track): picture untouched, sound = the file's own + the layer at its place and volume.
        if only == nil || only!.localizedCaseInsensitiveContains("mix") || only!.localizedCaseInsensitiveContains("audio") {
            let output = run.appendingPathComponent("out-A1_mix.mov")
            let mixed = run.appendingPathComponent("out-A1_mix_final.mov")
            let problems = await checkAudioMix(urls: urls, output: output, mixed: mixed, log: log)
            if problems.isEmpty { pass += 1; log("PASS A1 with A2's sound mixed in (4 s, half volume, from 3 s)") } else { fail += 1; log("FAIL A1 with A2's sound mixed in (4 s, half volume, from 3 s)\n    " + problems.joined(separator: "\n    ")) }
        }
        // Negative controls: files that are wrong on purpose. The checks above must reject every one of them.
        if only == nil || only == "controls" {
            log("--- negative controls (each must be caught)")
            let controls = await negativeControls(urls: urls, baseline: baseline, workDir: run, log: log)
            for (name, caught) in controls {
                if caught { pass += 1; log("PASS control: \(name) was caught") } else { fail += 1; log("FAIL control: \(name) was NOT caught — the check cannot be trusted") }
            }
        }
        log("verification done: pass \(pass), fail \(fail)")
        return (pass, fail)
    }

    // MARK: -

    /// A1 whole exported, then A2's sound (frames 60..<180 = 2..6 s) mixed in at 3 s at half volume with a short fade. The mixed file must
    /// keep every picture frame exactly (data and time), the same length, and carry the expected sum of the two sounds; its tone bursts
    /// must include the base's (every one of them still starts when its frame is shown).
    static func checkAudioMix(urls: [String: URL], output: URL, mixed: URL, log: (String) -> Void) async -> [String] {
        var problems: [String] = []
        let base = urls["A1"]!, other = urls["A2"]!
        func t(_ frames: Int) -> RationalTime { RationalTime(value: Int64(frames) * 20, timescale: 600) }
        let plan = EditPlan(segments: [CutSegment(source: base, start: t(0), end: t(360))],
                            audio: [AudioSegment(source: SourceRef(url: other), start: t(60), end: t(180), outputStart: t(90), volume: 0.5, fadeIn: 0.2, fadeOut: 0.2)])
        do { _ = try await CutExporter.exportAdaptive(plan: plan, destination: output, container: .mov, options: ExportOptions()) { _ in } } catch { return ["export failed: \(error.localizedDescription)"] }
        do {
            let mix = try await AudioMix.apply(exported: output, audio: plan.audio, to: mixed)
            mix.notes.forEach { log("    A1 mix: \($0)") }
            // A2 is a tone clip, so a mix that came back empty means the fixture lost its sound, not that the code is fine
            guard mix.mixed else { return ["nothing was mixed: A2 should have sound to lay over A1"] }
        } catch { return ["mixing failed: \(error.localizedDescription)"] }
        do {
            let report = try await AudioMix.verify(original: output, mixed: mixed, audio: plan.audio)
            report.details.forEach { log("    A1 mix: \($0)") }
            problems.append(contentsOf: report.failures.map { "mix verifier: \($0)" })
        } catch { problems.append("mix verifier threw: \(error.localizedDescription)") }
        // independent content check of the final file: every frame readable at its own time
        do {
            let result = try await ContentAnalyzer.analyze(mixed)
            if result.frames.count != 360 { problems.append("\(result.frames.count) readable frames, expected 360") }
            for f in result.frames where f.clip != 1 || abs(Double(f.index) / 30 - f.time) > 0.002 { problems.append("frame #\(f.index) of clip \(f.clip) shown at \(f.time) s"); break }
            let sourceBursts = try await ContentAnalyzer.analyze(base).bursts.count
            if result.bursts.count < sourceBursts { problems.append("\(result.bursts.count) tone bursts, fewer than the base's \(sourceBursts)") }
            log("    A1 mix: \(result.frames.count) frames, \(result.bursts.count) bursts (base \(sourceBursts))")
        } catch { problems.append("analyzer failed: \(error.localizedDescription)") }
        return problems
    }

    /// A1 whole (12 s, 30 fps) with a subtitle burned in from 3 s to 5 s at the bottom: all 360 frames still readable at their own times,
    /// the bottom band differs from the plain base only while the subtitle shows, and the rest of the picture never changes.
    static func checkSubtitleBurn(urls: [String: URL], output: URL, log: (String) -> Void) async -> [String] {
        var problems: [String] = []
        let base = urls["A1"]!
        func seconds(_ frames: Int) -> RationalTime { RationalTime(value: Int64(frames) * 20, timescale: 600) }
        var plan = EditPlan(segments: [CutSegment(source: base, start: seconds(0), end: seconds(360))],
                            subtitles: [SubtitleCue(start: seconds(90), end: seconds(150), text: "BOKKI burned-in subtitle test")], subtitleStyle: .default)
        do { plan = try await plan.snappedToFrames() } catch { return ["can't snap the plan: \(error.localizedDescription)"] }
        let prepared: PreparedPlan
        do { prepared = try await DissolvePlan.prepare(plan, burnSubtitles: true) } catch { return ["can't render the subtitle: \(error.localizedDescription)"] }
        defer { prepared.cleanup() }
        if !prepared.plan.segments.contains(where: { $0.prerendered }) { problems.append("the subtitle was not rendered") }
        do {
            let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: output, container: .mov, options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
            if !report.ok { problems.append(contentsOf: report.failures.map { "engine verifier: \($0)" }) }
        } catch { return problems + ["export failed: \(error.localizedDescription)"] }
        do {
            let result = try await ContentAnalyzer.analyze(output)
            if result.frames.count != 360 { problems.append("\(result.frames.count) readable frames, expected 360 (\(result.undecodableFrames) unreadable)") }
            for f in result.frames where f.clip != 1 || abs(Double(f.index) / 30 - f.time) > 0.002 { problems.append("frame #\(f.index) of clip \(f.clip) shown at \(f.time) s"); break }
        } catch { return problems + ["analyzer failed: \(error.localizedDescription)"] }
        func pixels(_ url: URL, _ t: Double) async throws -> (w: Int, h: Int, px: [UInt8]) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
            let image = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let d = ctx.data!.bindMemory(to: UInt8.self, capacity: image.width * image.height * 4)
            return (image.width, image.height, Array(UnsafeBufferPointer(start: d, count: image.width * image.height * 4)))
        }
        func difference(_ a: (w: Int, h: Int, px: [UInt8]), _ b: (w: Int, h: Int, px: [UInt8]), _ r: (Double, Double, Double, Double)) -> Double {
            guard a.w == b.w, a.h == b.h else { return .infinity }
            var sum = 0, n = 0
            for y in Int(Double(a.h) * r.1)..<Int(Double(a.h) * r.3) { for x in Int(Double(a.w) * r.0)..<Int(Double(a.w) * r.2) {
                let i = (y * a.w + x) * 4
                sum += abs(Int(a.px[i]) - Int(b.px[i])) + abs(Int(a.px[i + 1]) - Int(b.px[i + 1])) + abs(Int(a.px[i + 2]) - Int(b.px[i + 2])); n += 3
            } }
            return Double(sum) / Double(n)
        }
        let band = (0.3, 0.85, 0.7, 0.95), rest = (0.02, 0.3, 0.45, 0.5)       // the subtitle sits in the bottom band (y from the top); the rest never changes
        for (t, inside) in [(1.5, false), (3.5, true), (4.5, true), (7.0, false)] {
            do {
                let out = try await pixels(output, t), plain = try await pixels(base, t)
                let bandDiff = difference(out, plain, band), restDiff = difference(out, plain, rest)
                log(String(format: "    A1 subtitle at %.1f s: bottom band differs %.1f, untouched area differs %.1f", t, bandDiff, restDiff))
                if inside && bandDiff < 10 { problems.append(String(format: "at %.1f s the bottom band looks like the plain base (difference %.1f)", t, bandDiff)) }
                if !inside && bandDiff > 6 { problems.append(String(format: "at %.1f s, outside the subtitle, the bottom band differs (%.1f)", t, bandDiff)) }
                if restDiff > 6 { problems.append(String(format: "at %.1f s the untouched part of the picture changed (%.1f)", t, restDiff)) }
            } catch { problems.append("can't read a picture at \(t) s: \(error.localizedDescription)") }
        }
        return problems
    }

    /// A1 whole (12 s, 30 fps) with A2's frames 30..<120 drawn over it from 3 s, half the frame's size, centred at the bottom right.
    /// Checked: the engine's verification, every base frame still readable at its own time, the picture of the overlay area differs
    /// from the plain base only while the overlay shows, the rest of the picture does not change, and the sound is the base's alone.
    static func checkOverlay(urls: [String: URL], output: URL, log: (String) -> Void) async -> [String] {
        var problems: [String] = []
        let base = urls["A1"]!, top = urls["A2"]!
        func seconds(_ frames: Int) -> RationalTime { RationalTime(value: Int64(frames) * 20, timescale: 600) }
        let style = OverlayStyle(opacity: 1, scale: 0.5, centerX: 0.75, centerY: 0.75)
        var plan = EditPlan(segments: [CutSegment(source: base, start: seconds(0), end: seconds(360))],
                            overlays: [OverlaySegment(source: SourceRef(url: top), start: seconds(30), end: seconds(120), outputStart: seconds(90), style: style, volume: 0)])
        do { plan = try await plan.snappedToFrames() } catch { return ["can't snap the plan: \(error.localizedDescription)"] }
        let prepared: PreparedPlan
        do { prepared = try await DissolvePlan.prepare(plan) } catch { return ["can't render the overlay: \(error.localizedDescription)"] }
        defer { prepared.cleanup() }
        let exportPlan = prepared.plan
        if !exportPlan.segments.contains(where: { $0.prerendered }) { problems.append("the overlay was not rendered") }
        do {
            let (_, report, _) = try await CutExporter.exportVerified(plan: exportPlan, destination: output, container: .mov, options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
            if !report.ok { problems.append(contentsOf: report.failures.map { "engine verifier: \($0)" }) }
        } catch { return problems + ["export failed: \(error.localizedDescription)"] }
        let result: ContentAnalyzer.Result
        do { result = try await ContentAnalyzer.analyze(output) } catch { return problems + ["analyzer failed: \(error.localizedDescription)"] }
        if result.frames.count != 360 { problems.append("\(result.frames.count) readable frames, expected 360 (\(result.undecodableFrames) unreadable)") }
        for f in result.frames where f.clip != 1 || abs(Double(f.index) / 30 - f.time) > 0.002 {
            problems.append("frame #\(f.index) of clip \(f.clip) shown at \(f.time) s"); break
        }
        // pictures: output against the plain base at the same time
        func pixels(_ url: URL, _ t: Double) async throws -> (w: Int, h: Int, px: [UInt8]) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
            let image = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let d = ctx.data!.bindMemory(to: UInt8.self, capacity: image.width * image.height * 4)
            return (image.width, image.height, Array(UnsafeBufferPointer(start: d, count: image.width * image.height * 4)))
        }
        func difference(_ a: (w: Int, h: Int, px: [UInt8]), _ b: (w: Int, h: Int, px: [UInt8]), _ r: (Double, Double, Double, Double)) -> Double {
            guard a.w == b.w, a.h == b.h else { return .infinity }
            var sum = 0, n = 0
            for y in Int(Double(a.h) * r.1)..<Int(Double(a.h) * r.3) { for x in Int(Double(a.w) * r.0)..<Int(Double(a.w) * r.2) {
                let i = (y * a.w + x) * 4
                sum += abs(Int(a.px[i]) - Int(b.px[i])) + abs(Int(a.px[i + 1]) - Int(b.px[i + 1])) + abs(Int(a.px[i + 2]) - Int(b.px[i + 2])); n += 3
            } }
            return Double(sum) / Double(n)
        }
        let overlayArea = (0.55, 0.55, 0.95, 0.95), rest = (0.02, 0.3, 0.45, 0.45)       // the overlay covers x, y 0.5...1.0; a band of the base the overlay never touches
        for (t, inside) in [(1.5, false), (4.5, true), (5.5, true), (8.0, false)] {
            do {
                let out = try await pixels(output, t), plain = try await pixels(base, t)
                let areaDiff = difference(out, plain, overlayArea), restDiff = difference(out, plain, rest)
                log(String(format: "    A1 overlay at %.1f s: overlay area differs %.1f, untouched area differs %.1f", t, areaDiff, restDiff))
                if inside && areaDiff < 20 { problems.append(String(format: "at %.1f s the overlay area looks like the plain base (difference %.1f)", t, areaDiff)) }
                if !inside && areaDiff > 6 { problems.append(String(format: "at %.1f s, outside the overlay, the picture differs from the base (%.1f)", t, areaDiff)) }
                if restDiff > 6 { problems.append(String(format: "at %.1f s the untouched part of the picture changed (%.1f)", t, restDiff)) }
            } catch { problems.append("can't read a picture at \(t) s: \(error.localizedDescription)") }
        }
        // sound: the base's tone bursts only (the overlay is muted)
        let sourceBursts = (try? await ContentAnalyzer.analyze(base).bursts.count) ?? 24
        if result.bursts.count != sourceBursts { problems.append("\(result.bursts.count) tone bursts, the base has \(sourceBursts) (the overlay must be silent)") }
        log("    A1 overlay: \(result.frames.count) frames, \(result.bursts.count) bursts, \(exportPlan.segments.count) segments")
        return problems
    }

    /// Frames 30..<90, a 1 s gap, frames 120..<180 of A1 (30 fps): the output has 150 frames, the 30 in the middle black (no readable
    /// barcode) and silent, and the frames on both sides are exactly those cuts at exactly those times.
    static func checkGap(urls: [String: URL], output: URL, log: (String) -> Void) async -> [String] {
        var problems: [String] = []
        let source = urls["A1"]!
        func seg(_ from: Int, _ to: Int) -> CutSegment {
            CutSegment(source: source, start: RationalTime(value: Int64(from) * 20, timescale: 600), end: RationalTime(value: Int64(to) * 20, timescale: 600))
        }
        let gapLength = CMTime(value: 600, timescale: 600)
        var plan: EditPlan
        do { plan = try await EditPlan(segments: [seg(30, 90), .gap(seconds: gapLength), seg(120, 180)]).snappedToFrames() } catch { return ["can't snap the plan: \(error.localizedDescription)"] }
        let prepared: PreparedPlan
        do { prepared = try await DissolvePlan.prepare(plan) } catch { return ["can't render the gap: \(error.localizedDescription)"] }
        defer { prepared.cleanup() }
        plan = prepared.plan
        guard plan.segments.count == 3, plan.segments[1].prerendered else { return ["the prepared plan has \(plan.segments.count) segments; the middle one should be the rendered gap"] }
        let used: ExportOptions
        do { used = try await CutExporter.exportAdaptive(plan: plan, destination: output, container: .mov, options: ExportOptions()) { _ in }.options } catch { return ["export failed: \(error.localizedDescription)"] }
        do {
            let report = try await CutVerifier.verify(plan: plan, output: output, options: used) { _ in }
            if !report.ok { problems.append(contentsOf: report.failures.map { "engine verifier: \($0)" }) }
        } catch { problems.append("engine verifier threw: \(error.localizedDescription)") }
        let result: ContentAnalyzer.Result
        do { result = try await ContentAnalyzer.analyze(output) } catch { return problems + ["analyzer failed: \(error.localizedDescription)"] }
        if abs(result.duration - 5.0) > 0.05 { problems.append(String(format: "the output is %.3f s long, expected 5.000 s", result.duration)) }
        // a black picture reads as clip 0 (all-zero barcode); the clips are numbered from 1
        let black = result.frames.filter { $0.clip == 0 }, picture = result.frames.filter { $0.clip != 0 }
        if picture.count != 120 { problems.append("\(picture.count) readable frames, expected 120 (two cuts of 60)") }
        if black.count != 30 { problems.append("\(black.count) black frames, expected 30 (the 1 s gap)") }
        if let stray = black.first(where: { $0.time < 2.0 - 0.0005 || $0.time >= 3.0 - 0.0005 }) { problems.append("a black frame at \(stray.time) s lies outside the gap") }
        for f in picture {
            let inFirst = f.time < 2.0 - 0.0005
            let expectedIndex = inFirst ? 30 + Int((f.time * 30).rounded()) : 120 + Int(((f.time - 3.0) * 30).rounded())
            if f.index != expectedIndex { problems.append("frame #\(f.index) shown at \(f.time), expected #\(expectedIndex)"); break }
            if f.time > 2.0 - 0.0005 && f.time < 3.0 - 0.0005 { problems.append("a picture frame at \(f.time) s lies in the gap"); break }
        }
        if let burst = result.bursts.first(where: { $0.time > 2.0 + 0.02 && $0.time < 3.0 - 0.02 }) { problems.append("a sound burst at \(burst.time) s lies in the gap (should be silent)") }
        log("    A1 gap: \(picture.count) picture frames, \(black.count) black, \(result.bursts.count) bursts")
        return problems
    }

    /// For every burst: when it starts minus when the frame at that moment is shown (frame index = 15 x burst number).
    static func offsetsOfBursts(_ result: ContentAnalyzer.Result) -> [Double] {
        result.bursts.compactMap { burst in
            guard let frame = result.frames.min(by: { abs($0.time - burst.time) < abs($1.time - burst.time) }),
                  frame.index % VerifyVideoMaker.burstEvery == 0, (frame.index / VerifyVideoMaker.burstEvery) % 8 == burst.burst else { return nil }
            return burst.time - frame.time
        }
    }

    static func check(_ scenario: Scenario, urls: [String: URL], baseline: [String: Double], output: URL, prebuilt: Bool = false, log: (String) -> Void) async -> [String] {
        var problems: [String] = []
        let fpsOf = Dictionary(uniqueKeysWithValues: specs.map { ($0.name, Double($0.fps)) })
        let clipIDs = Dictionary(uniqueKeysWithValues: specs.map { ($0.name, $0.clip) })
        let segments = scenario.parts.map { part in
            CutSegment(source: urls[part.clip]!, start: RationalTime(value: Int64(part.from) * 600 / Int64(fpsOf[part.clip]!), timescale: 600), end: RationalTime(value: Int64(part.to) * 600 / Int64(fpsOf[part.clip]!), timescale: 600),
                       speed: part.speed, volume: part.volume, transitionOut: part.dissolve)
        }
        var plan: EditPlan
        do { plan = try await EditPlan(segments: segments).snappedToFrames() } catch { return ["can't snap the plan: \(error.localizedDescription)"] }
        // Dissolves are rendered first; the plan that is exported and checked has a short prerendered segment per dissolve and
        // the neighbouring parts shortened by it. `partOf[i]` is the part a segment came from (nil for a dissolve).
        let prepared: PreparedPlan
        do { prepared = try await DissolvePlan.prepare(plan) } catch { return ["can't prepare the dissolves: \(error.localizedDescription)"] }
        defer { prepared.cleanup() }
        plan = prepared.plan
        var partOf: [Int?] = [], segOfPart: [Int] = []
        for (i, segment) in plan.segments.enumerated() {
            if segment.prerendered { partOf.append(nil) } else { partOf.append(segOfPart.count); segOfPart.append(i) }
        }
        guard segOfPart.count == scenario.parts.count else { return ["the prepared plan has \(segOfPart.count) part segments for \(scenario.parts.count) parts"] }
        let dissolveSegments = Set(plan.segments.indices.filter { plan.segments[$0].prerendered })
        /// frame range of a part's segment in its own clip (shorter than the part's when a dissolve took its end or start)
        func frameRange(_ i: Int) -> (from: Int, to: Int) {
            let fps = fpsOf[scenario.parts[partOf[i]!].clip]!
            return (Int((plan.segments[i].start.seconds * fps).rounded()), Int((plan.segments[i].end.seconds * fps).rounded()))
        }

        var used = ExportOptions(conformJoins: scenario.conform)
        if !prebuilt {
            do {
                used = try await CutExporter.exportAdaptive(plan: plan, destination: output, container: .mov, options: ExportOptions(conformJoins: scenario.conform)) { _ in }.options
            } catch {
                if scenario.expectRefusal { return [] }
                return ["export failed: \(error.localizedDescription)"]
            }
            if scenario.expectRefusal { return ["the export should have been refused"] }
        }

        // 1. the engine's own verification
        do {
            let report = try await CutVerifier.verify(plan: plan, output: output, options: used) { _ in }
            if !report.ok { problems.append(contentsOf: report.failures.map { "engine verifier: \($0)" }) }
        } catch { problems.append("engine verifier threw: \(error.localizedDescription)") }

        // 2. independent content check
        let result: ContentAnalyzer.Result
        do { result = try await ContentAnalyzer.analyze(output) } catch { return problems + ["analyzer failed: \(error.localizedDescription)"] }
        // blended frames of a dissolve carry no readable barcode; nothing else may be unreadable
        let dissolveFrames = dissolveSegments.reduce(0) { $0 + Int((plan.segments[$1].duration.seconds * 30).rounded()) }
        if result.undecodableFrames > dissolveFrames { problems.append("\(result.undecodableFrames) frames have an unreadable barcode (\(dissolveFrames) allowed for dissolves)") }

        // Clips outside the reference format group (size, frame rate, codec, sample rate) are re-encoded to match it.
        // The reference is the group with the most kept footage, earliest part on a tie: the same rule as the engine's.
        func sameFormat(_ a: String, _ b: String) -> Bool {
            let x = specs.first { $0.name == a }!, y = specs.first { $0.name == b }!
            return x.width == y.width && x.height == y.height && x.fps == y.fps && x.hevc == y.hevc && x.sampleRate == y.sampleRate
        }
        let referencePart = scenario.parts.indices.max { i, j in
            func weight(_ k: Int) -> Double {
                scenario.parts.indices.filter { sameFormat(scenario.parts[$0].clip, scenario.parts[k].clip) }
                    .reduce(0) { $0 + plan.segments[segOfPart[$1]].sourceDuration.seconds }
            }
            let (wi, wj) = (weight(i), weight(j))
            return wi == wj ? i > j : wi < wj
        }!
        // in SEGMENT index space from here on
        let conformedParts = Set(scenario.parts.indices.filter { scenario.conform && !sameFormat(scenario.parts[$0].clip, scenario.parts[referencePart].clip) }.map { segOfPart[$0] })
        let targetFps = fpsOf[scenario.parts[referencePart].clip]!

        // expected frames and their times
        struct Expected { var clip: Int; var index: Int; var time: Double; var tolerance: Double }
        var expected: [Expected] = []
        let starts = plan.outputStarts
        var windows: [(part: Int, from: Double, to: Double)] = []
        var indicesCount: [Int] = []
        for (i, segment) in plan.segments.enumerated() {
            let outStart = starts[i].seconds
            if dissolveSegments.contains(i) {       // a dissolve: no barcode frames expected, only its window
                windows.append((i, outStart, outStart + segment.duration.seconds)); indicesCount.append(0); continue
            }
            let part = scenario.parts[partOf[i]!]
            let clip = clipIDs[part.clip]!
            let effective = segment.sourceDuration.seconds / segment.duration.seconds
            let fps = fpsOf[part.clip]!
            let (from, to) = frameRange(i)
            let first = Double(from) / fps
            var indices = Array(from..<to)
            if part.speed > 1 { indices = []; var n = 0; while from + Int((Double(n) * part.speed).rounded()) < to { indices.append(from + Int((Double(n) * part.speed).rounded())); n += 1 } }
            for index in indices {
                expected.append(Expected(clip: clip, index: index, time: outStart + (Double(index) / fps - first) / effective, tolerance: part.speed == 1 ? 0.0002 : 0.002))
            }
            windows.append((i, outStart, outStart + segment.duration.seconds))
            indicesCount.append(conformedParts.contains(i) ? 0 : indices.count)
            if conformedParts.contains(i) { expected.removeLast(indices.count) }
        }
        var exactFrames = 0, worstFrame = 0.0
        var cursorIndex = 0
        for (i, window) in windows.enumerated() {
            let frames = result.frames.filter { $0.time >= window.from - 0.0005 && $0.time < window.to - 0.0005 }
            if dissolveSegments.contains(i) {
                // the dissolve is as long as asked (to the frame), lies where the two cuts meet, and the few frames that still
                // read as a barcode (at its very ends) belong to the two clips around it
                let length = window.to - window.from
                let wanted = scenario.parts[partOf[i - 1]!].dissolve ?? 0
                if length > wanted + 0.001 || length < 0.1 - 0.001 { problems.append(String(format: "dissolve %d is %.3f s long, asked %.1f s", i, length, wanted)) }
                let neighbours = Set([clipIDs[scenario.parts[partOf[i - 1]!].clip]!, clipIDs[scenario.parts[partOf[i + 1]!].clip]!])
                if frames.contains(where: { !neighbours.contains($0.clip) }) { problems.append("dissolve \(i): frames of a clip that is not next to it") }
                log(String(format: "    %@: dissolve %d is %.3f s (asked %.1f s), %d frames still readable at its ends", scenario.name, i, length, wanted, frames.count))
                continue
            }
            let part = scenario.parts[partOf[i]!]
            let (from, to) = frameRange(i)
            if conformedParts.contains(i) {
                let duration = window.to - window.from, clip = clipIDs[part.clip]!
                let fd = 1 / targetFps
                if frames.isEmpty { problems.append("cut \(i + 1): no frames"); continue }
                if frames.contains(where: { $0.clip != clip }) { problems.append("cut \(i + 1): frames of another clip"); continue }
                if zip(frames, frames.dropFirst()).contains(where: { $1.index < $0.index }) { problems.append("cut \(i + 1): frames go backwards"); continue }
                let sourceFps = fpsOf[part.clip]!   // a clip with fewer frames than the target rate is not padded with copies
                if Double(frames.count) < duration * min(targetFps, sourceFps) - 2.5 || Double(frames.count) > duration * targetFps + 1.5 {
                    problems.append("cut \(i + 1): \(frames.count) frames in \(String(format: "%.3f", duration)) s at \(Int(targetFps)) fps")
                }
                if frames[0].index < from - 1 || frames[0].index > from + 2 { problems.append("cut \(i + 1) starts at frame #\(frames[0].index), expected #\(from)") }
                if frames.last!.index < to - 3 || frames.last!.index > to { problems.append("cut \(i + 1) ends at frame #\(frames.last!.index), expected about #\(to - 1)") }
                var worst = 0.0
                for f in frames { let k = ((f.time - window.from) / fd).rounded(); let e = abs(f.time - window.from - k * fd); if e > worst { worst = e; if ProcessInfo.processInfo.environment["BOKKI_DEBUG"] != nil { log("      worst frame: #\(f.index) at \(f.time), window starts \(window.from), k \(k)") } } }
                if worst > 0.005 { problems.append(String(format: "cut %d: frame times are off the %d fps grid by %.2f ms", i + 1, Int(targetFps), worst * 1000)) }
                log(String(format: "    %@: cut %d converted to %dx%d at %d fps: %d frames, #%d-#%d, grid error %.2f ms", scenario.name, i + 1, 0, 0, Int(targetFps), frames.count, frames[0].index, frames.last!.index, worst * 1000))
                continue
            }
            let want = Array(expected[cursorIndex..<(cursorIndex + indicesCount[i])])
            cursorIndex += indicesCount[i]
            if frames.count != want.count { problems.append("cut \(i + 1): frame count \(frames.count), expected \(want.count)"); continue }
            for (k, (got, exp)) in zip(frames, want).enumerated() {
                if got.clip != exp.clip || got.index != exp.index { problems.append("cut \(i + 1) frame \(k) is clip \(got.clip) #\(got.index), expected clip \(exp.clip) #\(exp.index)"); break }
                let error = abs(got.time - exp.time)
                worstFrame = max(worstFrame, error)
                if error > exp.tolerance { problems.append(String(format: "cut %d frame %d (#%d) is shown at %.4f s, expected %.4f s (off by %.3f ms)", i + 1, k, got.index, got.time, exp.time, error * 1000)); break }
            }
            exactFrames += want.count
        }
        log(String(format: "    %@: %d frames exact, worst display-time error %.3f ms", scenario.name, exactFrames, worstFrame * 1000))

        // bursts: each one that lies completely inside a kept stretch must start when its frame is shown
        var matched = Set<Int>()
        var worstBurst = 0.0
        var retimedExpected = 0, retimedMatched = 0
        for (i, segment) in plan.segments.enumerated() {
            guard let partIndex = partOf[i] else { continue }     // a dissolve's sound is a cross-fade: not a burst to match
            let part = scenario.parts[partIndex], clip = clipIDs[part.clip]!
            if part.speed >= 8 { continue }   // at 8x and more an 80 ms tone is a few milliseconds long: only frames and length are checked
            let outStart = starts[i].seconds
            let effective = segment.sourceDuration.seconds / segment.duration.seconds
            let fps = fpsOf[part.clip]!
            let (from, to) = frameRange(i)
            let first = Double(from) / fps, last = Double(to) / fps
            let allowed = part.speed == 1 && !conformedParts.contains(i) ? 0.0015 : (conformedParts.contains(i) && part.speed == 1 ? 0.003 : 0.04) / min(part.speed, 1)   // the stretcher's pre-echo grows with the stretch
            var deltas: [(Double, Double)] = []      // (output time, offset) of the retimed bursts, to look for drift
            var k = 0
            while Double(k) * 0.5 < last {
                let t = Double(k) * 0.5
                defer { k += 1 }
                guard t >= first, t + VerifyVideoMaker.burstLength <= last else { continue }
                let want = outStart + (t - first) / effective + (baseline[part.clip] ?? 0)
                // After time-stretching, a burst is too short for a reliable pitch reading: match by time alone.
                let candidates = result.bursts.enumerated().filter { _, b in (part.speed != 1 || (b.clip == clip && b.burst == k % 8)) && abs(b.time - want) < (part.speed == 1 ? 0.12 : 0.1) }
                if part.volume == 0 {
                    if !candidates.isEmpty { problems.append("muted cut \(i + 1) still has burst \(k)") }
                    continue
                }
                if part.speed != 1 { retimedExpected += 1 }
                guard let hit = candidates.min(by: { abs($0.element.time - want) < abs($1.element.time - want) }) else {
                    // a time stretcher may smear an isolated tone burst away; only exact-speed sound must keep every one
                    if part.speed == 1 { problems.append("cut \(i + 1): burst \(k) of \(part.clip) is missing") }
                    continue
                }
                if part.speed != 1 { retimedMatched += 1 }
                matched.insert(hit.offset)
                let delta = hit.element.time - want
                worstBurst = max(worstBurst, abs(delta))
                if part.speed != 1 { deltas.append((want, delta)); if ProcessInfo.processInfo.environment["BOKKI_DEBUG"] != nil { log(String(format: "        burst %d expected %.3f s, found %.3f s (%+.1f ms)", k, want, hit.element.time, delta * 1000)) } }
                if abs(delta) > allowed { problems.append(String(format: "cut %d: burst %d starts %+.3f ms from its frame (allowed %.1f ms)", i + 1, k, delta * 1000, allowed * 1000)) }
                if part.volume != 1, part.speed == 1, abs(Double(hit.element.peak) / (0.8 * part.volume) - 1) > 0.2 {
                    problems.append(String(format: "cut %d: burst %d peak %.2f, expected about %.2f for volume %.2f", i + 1, k, hit.element.peak, 0.8 * part.volume, part.volume))
                }
            }
            // Retimed sound may start a little early (the stretcher smears onsets) but must not drift:
            // the offset may not grow with time. Slope in seconds of offset per second of output.
            if deltas.count >= 4 {
                let n = Double(deltas.count)
                let mx = deltas.map(\.0).reduce(0, +) / n, my = deltas.map(\.1).reduce(0, +) / n
                let slope = deltas.map { ($0.0 - mx) * ($0.1 - my) }.reduce(0, +) / max(deltas.map { ($0.0 - mx) * ($0.0 - mx) }.reduce(0, +), 1e-9)
                log(String(format: "      cut %d (%.2gx): sound starts %.1f ms early on average, drift %+.2f ms per second, %d of %d bursts survived the stretching", i + 1, part.speed, -my * 1000, slope * 1000, deltas.count, retimedExpected))
                if abs(slope) > 0.006 { problems.append(String(format: "cut %d: retimed sound drifts by %+.2f ms per second", i + 1, slope * 1000)) }
            }
        }
        if retimedExpected >= 4, Double(retimedMatched) < 0.6 * Double(retimedExpected) { problems.append("retimed sound lost most of its bursts (\(retimedMatched) of \(retimedExpected))") }
        // sound that is not an expected burst (apart from burst fragments right at a cut) means wrong audio was kept
        for (n, burst) in result.bursts.enumerated() where !matched.contains(n) {
            let nearCut = windows.contains { abs(burst.time - $0.from) < 0.1 || abs(burst.time - $0.to) < 0.1 || (burst.time > $0.from - 0.06 && burst.time < $0.from + 0.06) }
            _ = nearCut
            let silent = windows.contains { w in
                guard let k = partOf[w.part] else { return burst.time >= w.from - 0.1 && burst.time <= w.to + 0.1 }   // faded sound inside a dissolve
                return (scenario.parts[k].volume == 0 || scenario.parts[k].speed >= 8) && burst.time >= w.from - 0.05 && burst.time <= w.to + 0.05
            }
            if !nearCut, !silent { problems.append(String(format: "unexpected sound at %.3f s (clip %d burst %d)", burst.time, burst.clip, burst.burst)) }
        }
        log(String(format: "    %@: %d bursts matched their frames, worst start error %.3f ms", scenario.name, matched.count, worstBurst * 1000))
        return problems
    }

    // MARK: - Negative controls

    static func negativeControls(urls: [String: URL], baseline: [String: Double], workDir: URL, log: @escaping (String) -> Void) async -> [(String, Bool)] {
        var results: [(String, Bool)] = []
        let good = Scenario(name: "control base", parts: [.init(clip: "A1", from: 100, to: 250)])
        let goodOutput = workDir.appendingPathComponent("control-good.mov")
        try? FileManager.default.removeItem(at: goodOutput)
        let plan = try? await EditPlan(segments: good.parts.map {
            CutSegment(source: urls[$0.clip]!, start: RationalTime(value: Int64($0.from) * 20, timescale: 600), end: RationalTime(value: Int64($0.to) * 20, timescale: 600))
        }).snappedToFrames()
        guard let plan, (try? await CutExporter.export(plan: plan, destination: goodOutput, container: .mov, options: ExportOptions()) { _ in }) != nil else { return [("could not build the control file", false)] }
        defer { try? FileManager.default.removeItem(at: goodOutput) }

        // 1. the file is right but the expectation says the cut started one frame later
        let shifted = Scenario(name: "control", parts: [.init(clip: "A1", from: 101, to: 251)])
        results.append(("a cut that is one frame off", !(await check(shifted, urls: urls, baseline: baseline, output: goodOutput, prebuilt: true, log: { _ in })).isEmpty))

        // 2. sound that is one video frame late / early (33 ms), everything else untouched
        for (name, delay) in [("sound one frame late", 1.0 / 30), ("sound one frame early", -1.0 / 30), ("sound 5 ms late", 0.005)] {
            let moved = workDir.appendingPathComponent("control-moved.mov")
            try? FileManager.default.removeItem(at: moved)
            if await remux(goodOutput, to: moved, audioDelay: delay) {
                let problems = await check(good, urls: urls, baseline: baseline, output: moved, prebuilt: true, log: { _ in })
                results.append((name, !problems.isEmpty))
            } else { results.append((name + " (could not build)", false)) }
            try? FileManager.default.removeItem(at: moved)
        }

        // 3. the right file but the plan says another volume
        let loud = Scenario(name: "control", parts: [.init(clip: "A1", from: 100, to: 250, volume: 0.5)])
        results.append(("full volume where half was expected", !(await check(loud, urls: urls, baseline: baseline, output: goodOutput, prebuilt: true, log: { _ in })).isEmpty))

        // 4. a different clip's footage with the same cut points
        let other = Scenario(name: "control", parts: [.init(clip: "A2", from: 100, to: 250)])
        results.append(("footage from the wrong clip", !(await check(other, urls: urls, baseline: baseline, output: goodOutput, prebuilt: true, log: { _ in })).isEmpty))
        return results
    }

    /// Copies `source` with the sound moved by `audioDelay` seconds (picture untouched).
    static func remux(_ source: URL, to destination: URL, audioDelay: Double) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let duration = try? await asset.load(.duration),
              let video = try? await asset.loadTracks(withMediaType: .video).first,
              let audio = try? await asset.loadTracks(withMediaType: .audio).first else { return false }
        let composition = AVMutableComposition()
        guard let cv = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return false }
        let shift = CMTime(seconds: abs(audioDelay), preferredTimescale: 48000)
        do {
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: video, at: .zero)
            if audioDelay >= 0 {
                try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeSubtract(duration, shift)), of: audio, at: shift)
            } else {
                try ca.insertTimeRange(CMTimeRange(start: shift, duration: CMTimeSubtract(duration, shift)), of: audio, at: .zero)
            }
        } catch { return false }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { return false }
        session.outputURL = destination
        session.outputFileType = .mov
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in session.exportAsynchronously { done.resume() } }
        return session.status == .completed
    }
}
