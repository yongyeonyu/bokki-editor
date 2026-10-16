import BOKKICore
import Foundation

// usage: bokki-cli <input> [-o <output.mov|mp4>] [--verify]
//        bokki-cli verify <source> <output>
var args = Array(CommandLine.arguments.dropFirst())

// bokki-cli plan <source> <start-end,start-end,...>   -> prints an EditPlan JSON (seconds; use --snap in `cut`)
// bokki-cli cut <plan.json> -o <out.mov|mp4> [--snap] [--verify]
// bokki-cli compat <file> <file> ...
// bokki-cli frames <file>
switch args.first {
case "plan":
    guard args.count == 3 else { fatalError("usage: bokki-cli plan <source> <start-end,start-end,...>") }
    let source = URL(fileURLWithPath: args[1])
    let segments = args[2].split(separator: ",").map { part -> CutSegment in
        let pair = part.split(separator: "-").map { Double($0)! }
        return CutSegment(
            source: source,
            start: RationalTime(value: Int64((pair[0] * 60000).rounded()), timescale: 60000),
            end: RationalTime(value: Int64((pair[1] * 60000).rounded()), timescale: 60000)
        )
    }
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(EditPlan(segments: segments)), as: UTF8.self))
    exit(0)
case "spike-splice":
    // bokki-cli spike-splice <in.mov> -o <out.mov> [--from 3] [--to 5] [--mbps 80]
    var rest = Array(args.dropFirst())
    func opt(_ name: String, _ fallback: Double) -> Double {
        if let i = rest.firstIndex(of: name), i + 1 < rest.count, let v = Double(rest[i + 1]) { rest.removeSubrange(i...i + 1); return v }
        return fallback
    }
    let from = opt("--from", 3), to = opt("--to", 5), mbps = opt("--mbps", 80)
    guard let o = rest.firstIndex(of: "-o"), o + 1 < rest.count, let inPath = rest.first else { fatalError("usage: bokki-cli spike-splice <in> -o <out>") }
    try await SpliceSpike.run(input: URL(fileURLWithPath: inPath), output: URL(fileURLWithPath: rest[o + 1]), reStart: from, reEnd: to, bitrate: Int(mbps * 1_000_000))
    exit(0)
case "frames":
    let grid = try await FrameGrid.load(URL(fileURLWithPath: args[1]))
    print("frames: \(grid.count)  end: \(grid.end.seconds)s")
    print("first 5:", grid.times.prefix(5).map { String(format: "%.5f", $0.seconds) }.joined(separator: " "))
    exit(0)
case "verifycut":
    var rest = Array(args.dropFirst()); let snap = rest.contains("--snap"); rest.removeAll { $0 == "--snap" }
    guard rest.count == 2 else { fatalError("usage: bokki-cli verifycut <plan.json> <output> [--snap]") }
    var plan = try EditPlan.load(from: URL(fileURLWithPath: rest[0]))
    if snap { plan = try await plan.snappedToFrames() }
    let report = try await CutVerifier.verify(plan: plan, output: URL(fileURLWithPath: rest[1])) { _ in }
    report.details.forEach { print("  \($0)") }
    print(report.ok ? "CUT VERIFIED" : "CUT MISMATCH")
    exit(report.ok ? 0 : 1)
case "compat":
    let issues = try await Compatibility.check(args.dropFirst().map { URL(fileURLWithPath: $0) })
    if issues.isEmpty { print("COMPATIBLE: " + tr("can be joined losslessly", "무손실로 이어붙일 수 있습니다")) } else { issues.forEach { print("INCOMPATIBLE: \($0)") } }
    exit(issues.isEmpty ? 0 : 1)
case "cut":
    var rest = Array(args.dropFirst())
    let snap = rest.contains("--snap"), doVerify = rest.contains("--verify")
    rest.removeAll { $0 == "--snap" || $0 == "--verify" }
    guard rest.count >= 3, let flag = rest.firstIndex(of: "-o"), flag + 1 < rest.count else { fatalError("usage: bokki-cli cut <plan.json> -o <out> [--snap] [--verify]") }
    let dest = URL(fileURLWithPath: rest[flag + 1])
    do {
        var plan = try EditPlan.load(from: URL(fileURLWithPath: rest[0]))
        if snap { plan = try await plan.snappedToFrames() }
        try? FileManager.default.removeItem(at: dest)
        let notes = try await CutExporter.export(plan: plan, destination: dest, container: dest.pathExtension.lowercased() == "mp4" ? .mp4 : .mov) { _ in }
        notes.forEach { print("note: \($0)") }
        print("wrote \(dest.path)  (\(plan.segments.count) segment(s), \(String(format: "%.4f", plan.totalDuration.seconds))s)")
        if doVerify {
            let report = try await CutVerifier.verify(plan: plan, output: dest) { _ in }
            report.details.forEach { print("  \($0)") }
            print(report.ok ? "CUT VERIFIED" : "CUT MISMATCH")
            exit(report.ok ? 0 : 1)
        }
    } catch {
        print("error: \(error.localizedDescription)"); exit(1)
    }
    exit(0)
default:
    break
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
guard let inputPath = args.first else {
    FileHandle.standardError.write(Data("usage: bokki-cli <input> [-o <output.mov|mp4>] [--verify]\n".utf8))
    exit(2)
}

let source = URL(fileURLWithPath: inputPath)
let destination = output ?? source.deletingPathExtension().appendingPathExtension("copy.mov")
let container: OutputContainer = destination.pathExtension.lowercased() == "mp4" ? .mp4 : .mov

if let info = await MediaProbe.probe(source) { print("source: \(info.summary)") }
try? FileManager.default.removeItem(at: destination)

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
