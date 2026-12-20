import AVFoundation
import BOKKICore
import BokkiEncoderCore

/// Run against one explicitly selected local movie. Does not query Photos or print camera metadata.
@main
struct HDRJoinCheck {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { throw CoreError("Expected input MOV and a new local output directory") }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let source = SourceRef(url: url)
        let signature = try await FormatSignature.read(url)
        guard max(signature.width, signature.height) >= 3840,
              signature.transfer.contains("HLG") || signature.transfer.contains("2084") || signature.transfer.contains("PQ") else {
            throw CoreError("Expected 4K HLG or PQ")
        }
        let grid = try await FrameGrid.load(url)
        let boundaries = grid.cleanSyncTimes.filter { grid.isCleanEnd($0) && $0 < grid.end } + [grid.end]
        let count = min(12, boundaries.count / 2)
        guard count >= 2 else { throw CoreError("Too few independent GOPs for a clean multi-cut check") }
        let cuts = (0..<count).map { i in
            CutSegment(source: source, start: RationalTime(boundaries[2 * i]), end: RationalTime(boundaries[2 * i + 1]))
        }
        let plan = EditPlan(segments: cuts)
        var options = ExportOptions()
        options.copyOnly = true
        options.requireCleanCuts = true
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let edit = root.appendingPathComponent("editor.mov")
        let out = root.appendingPathComponent("encoder.mov")
        let start = ProcessInfo.processInfo.systemUptime
        let result = try await CutExporter.exportVerified(plan: plan, destination: edit, options: options,
            provider: FileSourceProvider(grids: [source: grid]), progress: { _ in }, verifyProgress: { _ in })
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard result.report.ok else { throw CoreError(result.report.failures.joined(separator: "\n")) }
        try await LosslessCopy.copy(source: edit, destination: out, fileType: .mov,
            options: .init(copiesMetadataTracks: true, preservesOriginalContainer: true))
        guard FileManager.default.contentsEqual(atPath: edit.path, andPath: out.path) else {
            throw CoreError("Encoder copy differs from editor output")
        }
        let final = try await FormatSignature.read(out)
        guard final.codec == signature.codec, final.width == signature.width, final.height == signature.height,
              final.transform == signature.transform, final.primaries == signature.primaries,
              final.transfer == signature.transfer, final.matrix == signature.matrix,
              final.fullRange == signature.fullRange, final.dolbyVisionProfile == signature.dolbyVisionProfile,
              final.codecConfiguration == signature.codecConfiguration, final.audio == signature.audio else {
            throw CoreError("Picture configuration, orientation, HDR or audio layout changed")
        }
        let original = await BokkiCapture.read(try await AVURLAsset(url: url).load(.metadata))
        let processed = await BokkiCapture.read(try await AVURLAsset(url: out).load(.metadata))
        guard original.qrProcessed == processed.qrProcessed, original.calibrationApplied == processed.calibrationApplied,
              original.lookApplied == processed.lookApplied else { throw CoreError("Camera or Filter flags changed") }
        print("verified cuts", count, "export seconds", elapsed, "HDR", final.transfer,
              "camera flags present", original.recognized, "encoder identical")
    }
}
