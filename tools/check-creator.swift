// Build with the adjacent CAM's BokkiCreatorLibrary.swift and current Editor macOS products.
// tools/check-creator.sh supplies these paths and an optional folder of synthetic Filter exports.
import AVFoundation
import BOKKICore
import Foundation

@main struct CheckCreator {
    enum Failure: Error { case mismatch(String) }
    static func check(_ ok: Bool, _ stage: String) throws {
        if !ok { throw Failure.mismatch(stage) }
    }

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("Creator check failed: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        var cam = CreatorLibrary()
        guard let id = cam.create("Bangkok", now: start) else { throw Failure.mismatch("create") }
        cam.configure(.selected, project: id, now: start)
        let origin = start.timeIntervalSince1970
        func record(_ key: String, at seconds: Double, _ kind: CreatorAsset.Kind, _ role: CreatorAsset.Role) {
            cam.receive(CreatorAsset(localIdentifier: key, kind: kind, capturedAt: origin + seconds,
                                     duration: kind == .video ? 4 : 0, role: role), now: start.addingTimeInterval(100))
        }
        record("late", at: 12, .video, .primary)
        record("photo", at: 6, .photo, .primary)
        record("raw", at: 1, .video, .original)
        record("done", at: 1, .video, .processed)
        let file = try JSONEncoder().encode(cam.projects[0])
        let doc = try BOKKICore.CreatorProject.read(file, expected: id)
        let refs = doc.assets.map { item in
            let photo = item.kind == .photo
            return (item.localIdentifier, ClipRef(assetIdentifier: (photo ? ClipRef.creatorPhotoPrefix : "") + item.localIdentifier,
                       filename: "synthetic", creationDate: nil, pixelWidth: 256, pixelHeight: 144,
                       duration: RationalTime(value: photo ? 3 : 4, timescale: 1)))
        }
        let edit = try doc.assemble(Dictionary(uniqueKeysWithValues: refs), photos: true)
        let restored = try EditProject.decode(edit.jsonData())
        try check(restored.id == id && restored.name == "Bangkok", "reopen")
        try check(restored.cuts.compactMap { restored.clip($0.clipID)?.assetIdentifier } == ["done", "late"], "order")
        try check(restored.overlayList.count == 1 && restored.overlayList[0].timelineStart.seconds == 3 &&
                  restored.overlayList[0].duration.seconds == 1 && restored.timelineDuration.seconds == 8, "gap")
        print("CAM writer → Editor reader → save/reopen, paired videos and 1 s overlay OK")
        if CommandLine.arguments.count < 2 { return }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let work = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        if CommandLine.arguments.count > 2 {
            let chart = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            for name in ["A6-input", "A6-filter", "P3-input", "P3-filter"] {
                let source = chart.appendingPathComponent(name + ".mov")
                let duration = try await AVURLAsset(url: source).load(.duration)
                let segment = CutSegment(source: source, start: RationalTime(.zero), end: RationalTime(duration))
                let result = work.appendingPathComponent("chart.mov")
                defer { try? FileManager.default.removeItem(at: result) }
                var options = ExportOptions()
                options.copyOnly = true
                let export = try await CutExporter.exportVerified(plan: EditPlan(segments: [segment]), destination: result,
                    options: options, progress: { _ in }, verifyProgress: { _ in })
                try check(export.report.ok, name + " verification")
                try check(try Data(contentsOf: source) == Data(contentsOf: result), name + " unchanged file")
                let frames = try await FrameGrid.load(result)
                try check(frames.count == 60 && frames.end == CMTime(value: 60_060, timescale: 30_000), name + " timing")
                print(name, "→ Editor: all 60 frames, exact file and end time OK")
            }
        }
        for (index, name) in ["filter-ntsc-output", "filter-consumed-qr"].enumerated() {
            let source = folder.appendingPathComponent(name + ".mov")
            let input = try await FrameGrid.load(source)
            let part = CutSegment(source: source, start: RationalTime(.zero), end: RationalTime(input.end))
            var options = ExportOptions()
            options.copyOnly = true
            let result = work.appendingPathComponent("edit-\(index).mov")
            let copy = work.appendingPathComponent("copy-\(index).mov")
            let export = try await CutExporter.exportVerified(plan: EditPlan(segments: [part]), destination: result,
                options: options, progress: { _ in }, verifyProgress: { _ in })
            try check(export.report.ok, "verified copy")
            try await Remuxer.remux(source: result, destination: copy, container: .mov) { _ in }
            try check(try Data(contentsOf: result) == Data(contentsOf: copy), "identical MOV")
            let flags = await BokkiCapture.read(try await AVURLAsset(url: copy).load(.metadata))
            try check(flags.qrProcessed == (index == 1) && flags.calibrationApplied == (index == 0 ? true : nil) && flags.recipe == nil, "independent markers")
            let output = try await FrameGrid.load(copy)
            try check(input.times == output.times, "presentation timestamps")
            print(name, "→ Editor → Encoder:", input.count, "frame timestamps, independent markers and bytes OK")
        }
    }
}
