import AVFoundation

/// Compile with the engine sources. See docs/TESTING.md for the synthetic input and build command.
/// Use -D LEGACY_PREVIEW only when compiling against the pre-optimization sources.
@main
struct CutBenchmark {
    static func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

    static func main() async throws {
        let exportOnly = CommandLine.arguments.last == "--export-only"
        guard CommandLine.arguments.count == (exportOnly ? 4 : 3) else {
            throw CoreError("Expected an input MOV and a new output directory.")
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let source = SourceRef(url: url)
        let start = now()
        let grid = try await FrameGrid.load(url)
        guard grid.count == 18_000, grid.hasReordering else { throw CoreError("Unexpected fixture") }
        print("Frame list load (ms)", now() - start)
        var options = ExportOptions(conformJoins: true)
        options.requireCleanCuts = true
        options.copyOnly = true
        let grids = [source: grid]

        func plan(_ n: Int, offset: Int = 0) -> EditPlan {
            let segments = (0..<n).map { i -> CutSegment in
                let j = 30 * (1 + i * (594 / n)) + offset
                return CutSegment(source: source, start: RationalTime(grid.times[j]), end: RationalTime(grid.times[j + 30]))
            }
            return EditPlan(segments: segments)
        }

        if exportOnly {
            #if LEGACY_EXPORT || LEGACY_PREVIEW
            let provider = FileSourceProvider()
            #else
            let provider = FileSourceProvider(grids: grids)
            #endif
            // Include all file writing, retry and verification work. Exclude initial editor loading.
            for n in [1, 12, 60] {
                let edit = n == 1 ? EditPlan(segments: [
                    CutSegment(source: source, start: RationalTime(grid.times[9000]), end: RationalTime(grid.times[9150]))
                ]) : plan(n)
                var saves: [Double] = []
                for i in 0...3 {
                    let dest = output.appendingPathComponent("cuts-\(n)-\(i).mov")
                    let start = now()
                    CutExporter.perfTrace = { line in
                        if line.hasPrefix("round ") { print(n, i, line, "elapsed ms", now() - start) }
                    }
                    defer { CutExporter.perfTrace = nil }
                    let result = try await CutExporter.exportVerified(plan: edit, destination: dest, options: options,
                        provider: provider, progress: { _ in }, verifyProgress: { _ in })
                    let elapsed = now() - start
                    guard result.report.ok else { throw CoreError(result.report.failures.joined(separator: "\n")) }
                    print(n, i, "verified ms", elapsed)
                    if i > 0 { saves.append(elapsed) }
                }
                print(n, "cuts, verified export median ms", saves.sorted()[1])
            }
            return
        }

        // Timeline labels include between-keyframe starts. The strict check and export use aligned cuts.
        for n in [1, 12, 60] {
            let aligned = plan(n), mixed = plan(n, offset: 7)
            var times = [[Double]](repeating: [], count: 3)
            for i in 0...5 {
                let a = now()
                let kinds = try await CutExporter.segmentKinds(plan: mixed, options: options, grids: grids)
                let b = now()
                let why = try await CutExporter.copyObstacle(plan: aligned, options: options, grids: grids)
                let c = now()
                #if LEGACY_PREVIEW
                let preview = try await CutExporter.preview(plan: aligned, options: options)
                #else
                let preview = try await CutExporter.preview(plan: aligned, options: options, grids: grids)
                #endif
                let d = now()
                guard kinds.count == n, why == nil, preview.isFullyLossless,
                      abs(preview.copiedSeconds - Double(n) * 1.001) < 1e-6 else {
                    throw CoreError(why ?? "Unexpected copy plan")
                }
                if i > 0 {
                    times[0].append(b - a)
                    times[1].append(c - b)
                    times[2].append(d - c)
                }
            }
            print(n, "cuts, median ms (labels, strict check, preview)", times.map { $0.sorted()[2] })
        }

        var saves: [Double] = []
        let edit = plan(12)
        for i in 0...3 {
            let destination = output.appendingPathComponent("output-\(i).mov")
            let start = now()
            let result = try await CutExporter.exportVerified(plan: edit, destination: destination, options: options,
                                                              progress: { _ in }, verifyProgress: { _ in })
            let elapsed = now() - start
            guard result.report.ok else { throw CoreError(result.report.failures.joined(separator: "\n")) }
            if i > 0 { saves.append(elapsed) }
        }
        print("12 cuts, verified export median ms", saves.sorted()[1])
    }
}
