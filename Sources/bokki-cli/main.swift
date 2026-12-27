import AVFoundation
import BOKKICore
import Foundation

// usage: bokki-cli <input> [-o <output.mov|mp4>] [--verify]
//        bokki-cli verify <source> <output>
var args = Array(CommandLine.arguments.dropFirst())

// bokki-cli plan <source> <start-end[xSPEED][vVOLUME],...>   -> prints an EditPlan JSON (seconds; use --snap in `cut`)
// bokki-cli cut <plan.json> -o <out.mov|mp4> [--snap] [--verify]
// bokki-cli compat <file> <file> ...
// bokki-cli frames <file>
private func usageError(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

private func number<S: StringProtocol>(_ text: S) -> Double {
    guard let value = Double(text), value.isFinite else { usageError("Expected a finite number") }
    return value
}

private func tick(_ seconds: Double) -> RationalTime {
    guard seconds >= 0, let value = Int64(exactly: (seconds * 60000).rounded()) else {
        usageError("Time out of range")
    }
    return RationalTime(value: value, timescale: 60000)
}

private func interval<S: StringProtocol>(_ text: S) -> (start: RationalTime, end: RationalTime) {
    let parts = text.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 2 else { usageError("Expected start-end") }
    let start = tick(number(parts[0])), end = tick(number(parts[1]))
    guard end > start else { usageError("The end must be after the start") }
    return (start, end)
}

do {
switch args.first {
case "plan":
    guard (3...5).contains(args.count) else { usageError("usage: bokki-cli plan <source> <start-end,start-end,...> [overlays outStart:from-to[:opacity:scale:cx:cy[:volume]];...] [sounds file|outStart|from-to|volume[|fadeIn|fadeOut];...]") }
    let source = URL(fileURLWithPath: args[1])
    let segments = args[2].split(separator: ",", omittingEmptySubsequences: false).map { part -> CutSegment in
        // "g1.5" is an empty stretch (a gap) of 1.5 s: black picture and silence
        if part.hasPrefix("g") {
            let gap = tick(number(part.dropFirst()))
            guard gap.value > 0 else { usageError("Expected a positive gap") }
            return CutSegment.gap(seconds: gap.cmTime)
        }
        // "2-8", "2-8x2" (2x speed), "2-8v0.5" (half volume), "2-8x0.5v0" (half speed, muted)
        var text = String(part), speed = 1.0, volume = 1.0
        if let v = text.firstIndex(of: "v") { volume = number(text[text.index(after: v)...]); text = String(text[..<v]) }
        if let x = text.firstIndex(of: "x") { speed = number(text[text.index(after: x)...]); text = String(text[..<x]) }
        guard speed > 0, (speed * 1000).rounded() <= Double(Int32.max), volume >= 0 else {
            usageError("Invalid speed or volume")
        }
        let pair = interval(text)
        return CutSegment(source: source, start: pair.start, end: pair.end, speed: speed, volume: volume)
    }
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    // overlays of the same video: "2:5-8:0.8:0.4:0.75:0.75" = shown from 5 s to 8 s of the source, starting 2 s into the output
    var overlays: [OverlaySegment] = []
    if args.count >= 4, args[3] != "-" {
        for item in args[3].split(separator: ";") {
            let f = item.split(separator: ":", omittingEmptySubsequences: false)
            guard f.count >= 2, !f[0].isEmpty else { usageError("Bad overlay") }
            let at = tick(number(f[0]))
            let range = interval(f[1])
            func v(_ i: Int, _ d: Double) -> Double { f.count > i && !f[i].isEmpty ? number(f[i]) : d }
            overlays.append(OverlaySegment(source: SourceRef(url: source), start: range.start, end: range.end,
                                           outputStart: at,
                                           style: OverlayStyle(opacity: v(2, 1), scale: v(3, 0.4), centerX: v(4, 0.75), centerY: v(5, 0.75)), volume: v(6, 0)))
        }
    }
    var sounds: [AudioSegment] = []
    if args.count == 5 {
        for item in args[4].split(separator: ";") {
            let f = item.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count >= 3, !f[0].isEmpty else { usageError("Bad sound") }
            let at = tick(number(f[1]))
            let range = interval(f[2])
            func v(_ i: Int, _ d: Double) -> Double { f.count > i && !f[i].isEmpty ? number(f[i]) : d }
            sounds.append(AudioSegment(source: SourceRef(url: URL(fileURLWithPath: String(f[0]))), start: range.start, end: range.end,
                                       outputStart: at, volume: v(3, 1), fadeIn: v(4, 0), fadeOut: v(5, 0)))
        }
    }
    print(String(decoding: try encoder.encode(EditPlan(segments: segments, overlays: overlays, audio: sounds)), as: UTF8.self))
    exit(0)
case "flatten":
    guard args.count == 3 else { usageError("usage: bokki-cli flatten <in> <out.mov>") }
    let result = try await Flattener.flatten(AVURLAsset(url: URL(fileURLWithPath: args[1])), to: URL(fileURLWithPath: args[2]))
    print("flattened to \(result.url.path)" + (result.reencoded ? " (re-encoded)" : " (pictures untouched)"))
    exit(0)
case "frames":
    guard args.count >= 2 else { usageError("usage: bokki-cli frames <file>") }
    let grid = try await FrameGrid.load(URL(fileURLWithPath: args[1]))
    print("frames: \(grid.count)  end: \(grid.end.seconds)s")
    print("first 5:", grid.times.prefix(5).map { String(format: "%.5f", $0.seconds) }.joined(separator: " "))
    if args.count > 2 { for (i, t) in grid.times.enumerated() { print(i, String(format: "%.6f", t.seconds)) } }
    exit(0)
case "verifycut":
    var rest = Array(args.dropFirst()); let snap = rest.contains("--snap"); let options = ExportOptions(privacyCut: !rest.contains("--no-privacy"), forceRender: rest.contains("--render-all") ? Set(0..<1000) : [], conformJoins: rest.contains("--conform")); rest.removeAll { $0 == "--snap" || $0 == "--no-privacy" || $0 == "--render-all" || $0 == "--conform" }
    guard rest.count == 2 else { usageError("usage: bokki-cli verifycut <plan.json> <output> [--snap]") }
    var plan = try EditPlan.load(from: URL(fileURLWithPath: rest[0]))
    if snap { plan = try await plan.snappedToFrames() }
    let report = try await CutVerifier.verify(plan: plan, output: URL(fileURLWithPath: rest[1]), options: options) { _ in }
    report.details.forEach { print("  \($0)") }
    print(report.ok ? "CUT VERIFIED" : "CUT MISMATCH")
    exit(report.ok ? 0 : 1)
case "compat":
    let issues = try await Compatibility.check(args.dropFirst().map { URL(fileURLWithPath: $0) })
    if issues.isEmpty { print("COMPATIBLE: " + tr("can be joined losslessly", "무손실로 이어붙일 수 있습니다")) } else { issues.forEach { print("INCOMPATIBLE: \($0)") } }
    exit(issues.isEmpty ? 0 : 1)
case "cut":
    var rest = Array(args.dropFirst())
    let snap = rest.contains("--snap"), doVerify = rest.contains("--verify"), auto = rest.contains("--auto")
    var options = ExportOptions(privacyCut: !rest.contains("--no-privacy"), forceRender: rest.contains("--render-all") ? Set(0..<1000) : [], conformJoins: rest.contains("--conform"))
    // --canvas=9:16|1:1|16:9  --preset=1080|720|small  --fill
    func flagValue(_ name: String) -> String? { rest.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) } }
    let canvasFlag = flagValue("canvas"), presetFlag = flagValue("preset"), fillFlag = rest.contains("--fill"), fpsFlag = flagValue("fps").flatMap(Double.init)
    rest.removeAll { $0.hasPrefix("--canvas=") || $0.hasPrefix("--preset=") || $0.hasPrefix("--fps=") || $0 == "--fill" }
    rest.removeAll { $0 == "--snap" || $0 == "--verify" || $0 == "--auto" || $0 == "--no-privacy" || $0 == "--render-all" || $0 == "--conform" }
    guard rest.count >= 3, let flag = rest.firstIndex(of: "-o"), flag + 1 < rest.count else { usageError("usage: bokki-cli cut <plan.json> -o <out> [--snap] [--verify]") }
    let dest = URL(fileURLWithPath: rest[flag + 1])
    func runCut() async throws -> Int32 {
        var plan = try EditPlan.load(from: URL(fileURLWithPath: rest[0]))
        if snap { plan = try await plan.snappedToFrames() }
        if canvasFlag != nil || presetFlag != nil || fpsFlag != nil, let size = try await CutExporter.referenceDisplaySize(plan: plan) {
            let canvas: OutputSpec.Canvas = ["9:16": .portrait, "1:1": .square, "16:9": .landscape][canvasFlag ?? ""] ?? .original
            let preset: OutputSpec.Preset = ["1080": .hd1080, "720": .hd720, "small": .small][presetFlag ?? ""] ?? .original
            options.output = OutputSpec.make(canvas: canvas, preset: preset, fit: fillFlag ? .fill : .fit, reference: size, frameRate: fpsFlag)
            print("output: \(options.output.map { "\($0.width)x\($0.height) \($0.fit.rawValue)" } ?? "original")")
        }
        let prepared = try await DissolvePlan.prepare(plan, output: options.output)
        defer { prepared.cleanup() }
        plan = prepared.plan
        if auto {
            // export, verify, and re-encode only the cuts that fail (what the app does)
            let (notes, report, _) = try await CutExporter.exportVerified(plan: plan, destination: dest, container: dest.pathExtension.lowercased() == "mp4" ? .mp4 : .mov,
                                                                          options: options, onRound: { print("round \($0)") },
                                                                          progress: { p in if ProcessInfo.processInfo.environment["BOKKI_PROGRESS"] != nil { print(String(format: "progress %.2f", p)) } },
                                                                          verifyProgress: { _ in })
            (prepared.notes + notes).forEach { print("note: \($0)") }
            print("wrote \(dest.path)  (\(plan.segments.count) segment(s), \(String(format: "%.4f", plan.totalDuration.seconds))s)")
            report.details.forEach { print("  \($0)") }
            print(report.ok ? "CUT VERIFIED" : "CUT MISMATCH")
            return report.ok ? 0 : 1
        }
        let (notes, used) = try await CutExporter.exportAdaptive(plan: plan, destination: dest, container: dest.pathExtension.lowercased() == "mp4" ? .mp4 : .mov, options: options) { _ in }
        (prepared.notes + notes).forEach { print("note: \($0)") }
        print("wrote \(dest.path)  (\(plan.segments.count) segment(s), \(String(format: "%.4f", plan.totalDuration.seconds))s)")
        var verified = true
        if doVerify {
            let report = try await CutVerifier.verify(plan: plan, output: dest, options: used) { _ in }
            report.details.forEach { print("  \($0)") }
            print(report.ok ? "CUT VERIFIED" : "CUT MISMATCH")
            verified = report.ok
        }
        if !plan.audio.isEmpty {
            // sound laid over the export: mixed into a copy, then checked against the export
            let mixedURL = dest.deletingLastPathComponent().appendingPathComponent("mixed-" + dest.lastPathComponent)
            let mix = try await AudioMix.apply(exported: dest, audio: plan.audio, to: mixedURL, container: dest.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
            mix.notes.forEach { print("note: \($0)") }
            guard mix.mixed else {
                // every layer turned out silent: the export is still the file the user asked for, so this is not a failure
                print("NOTHING TO MIX — kept \(dest.path)")
                return verified ? 0 : 1
            }
            let report = try await AudioMix.verify(original: dest, mixed: mixedURL, audio: plan.audio)
            report.details.forEach { print("  mix: \($0)") }
            report.failures.forEach { print("  mix FAILED: \($0)") }
            print(report.ok ? "MIX VERIFIED -> \(mixedURL.path)" : "MIX MISMATCH")
            return verified && report.ok ? 0 : 1
        }
        return verified ? 0 : 1
    }
    do {
        exit(try await runCut())
    } catch {
        print("error: \(error.localizedDescription)")
        if ProcessInfo.processInfo.environment["BOKKI_DEBUG"] != nil { print("debug: \(error)") }
        exit(1)
    }
default:
    break
}
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}

if args.first == "verify" {
    guard args.count == 3 else {
        FileHandle.standardError.write(Data("usage: bokki-cli verify <source> <output>\n".utf8))
        exit(2)
    }
    do {
        let report = try await Verifier.verify(
            source: URL(fileURLWithPath: args[1]),
            destination: URL(fileURLWithPath: args[2])
        ) { _ in }
        report.details.forEach { print("  \($0)") }
        print(report.ok ? "VERIFIED: bit-identical streams" : "MISMATCH")
        exit(report.ok ? 0 : 1)
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
}
let verify = args.contains("--verify")
args.removeAll { $0 == "--verify" }

var output: URL?
if let flag = args.firstIndex(of: "-o"), flag + 1 < args.count {
    output = URL(fileURLWithPath: args[flag + 1])
    args.removeSubrange(flag...flag + 1)
}
guard args.count == 1, let inputPath = args.first else {
    FileHandle.standardError.write(Data("usage: bokki-cli <input> [-o <output.mov|mp4>] [--verify]\n".utf8))
    exit(2)
}

let source = URL(fileURLWithPath: inputPath)
let destination = output ?? source.deletingPathExtension().appendingPathExtension("copy.mov")
let container: OutputContainer = destination.pathExtension.lowercased() == "mp4" ? .mp4 : .mov

if let info = await MediaProbe.probe(source) { print("source: \(info.summary)") }

do {
    try await Remuxer.remux(source: source, destination: destination, container: container) { _ in }
    print("\nwrote \(destination.path)")
    if let info = await MediaProbe.probe(destination) { print("output: \(info.summary)") }

    if verify {
        let report = try await Verifier.verify(source: source, destination: destination) { _ in }
        report.details.forEach { print("  \($0)") }
        print(report.ok ? "VERIFIED: bit-identical streams" : "MISMATCH")
        exit(report.ok ? 0 : 1)
    }
} catch {
    print("\nerror: \(error.localizedDescription)")
    exit(1)
}
