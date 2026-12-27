import AVFoundation
import BOKKICore
import BOKKIVerifyKit
import Foundation
import Photos

/// `-verifyrun`: builds the verification clips on the device and runs every cut/join/volume/speed scenario on them,
/// checking frames and sound independently of the engine's verifier. Writes `Documents/verify.log`.
/// `-verifysave` additionally adds the three source clips to the Photos library so they can be tried by hand.
@MainActor
enum VerifyRunner {
    /// `-makeslomo`: a 240 fps test movie (frame numbers and tones as in the other test clips) saved to Photos, to see how
    /// Photos presents high-frame-rate footage and what PhotoKit returns for it. Result: `Documents/slomo.log`.
    static func makeSlowMo(library: PhotoLibrary) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let logURL = docs.appendingPathComponent("slomo.log")
        try? FileManager.default.removeItem(at: logURL)
        func log(_ text: String) {
            let line = text + "\n"
            if let handle = try? FileHandle(forWritingTo: logURL) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() } else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("slomo-240-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try await VerifyVideoMaker.make(.init(clip: 5, hevc: true, sampleRate: 48000, seconds: 4, name: "S", width: 1280, height: 720, fps: 240), to: url)
            log("made 240 fps movie")
            let id = try await library.saveVideo(at: url, like: nil)
            log("saved: \(id)")
            guard let saved = library.asset(id: id) else { log("asset not found"); return }
            log("subtypes raw \(saved.mediaSubtypes.rawValue), highFrameRate \(saved.mediaSubtypes.contains(.videoHighFrameRate)), duration \(saved.duration)")
            for version in [PHVideoRequestOptionsVersion.current, .original] {
                let options = PHVideoRequestOptions()
                options.version = version
                options.deliveryMode = .highQualityFormat
                options.isNetworkAccessAllowed = true
                let text: String = await withCheckedContinuation { c in
                    PHImageManager.default().requestAVAsset(forVideo: saved, options: options) { av, _, _ in
                        c.resume(returning: av.map { "\(type(of: $0)) duration \($0.duration.seconds)" } ?? "nil")
                    }
                }
                log("requestAVAsset(\(version == .current ? "current" : "original")): \(text)")
            }
        } catch { log("failed: \(error)") }
        try? "done".write(to: docs.appendingPathComponent("slomo.done"), atomically: true, encoding: .utf8)
    }

    /// `-slomotest`: opens the 240 fps test movie from Photos the way the editor does (flattening the slow-motion composition),
    /// looks at what came out, and cuts it. Result: `Documents/slomo-test.log`.
    static func slowMoTest(library: PhotoLibrary) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let logURL = docs.appendingPathComponent("slomo-test.log")
        try? FileManager.default.removeItem(at: logURL)
        func log(_ text: String) {
            let line = text + "\n"
            if let handle = try? FileHandle(forWritingTo: logURL) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() } else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
        }
        defer { try? "done".write(to: docs.appendingPathComponent("slomo-test.done"), atomically: true, encoding: .utf8) }
        try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("flattened"))   // open it afresh
        var found: PHAsset?
        library.videos.enumerateObjects { a, _, _ in if a.mediaSubtypes.contains(.videoHighFrameRate), a.pixelWidth == 1280, abs(a.duration - 4) < 0.5 { found = a } }
        guard let asset = found else { log("no 240 fps test movie in the library (run -makeslomo first)"); return }
        do {
            let started = Date()
            let (clip, video) = try await library.makeClip(for: asset)
            log(String(format: "opened in %.1f s: %@, clip duration %.3f s", Date().timeIntervalSince(started), video.url.lastPathComponent, clip.duration.seconds))
            let source = try await ContentAnalyzer.analyze(video.url)
            log("flattened file: " + ContentAnalyzer.summary(source).split(separator: "\n").prefix(6).joined(separator: "\n"))
            let times = source.frames.map(\.time)
            if times.count > 3 {
                let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
                log(String(format: "frame spacing: min %.4f s, max %.4f s, frames %d (indices %d...%d)", gaps.min() ?? 0, gaps.max() ?? 0, times.count, source.frames.first?.index ?? 0, source.frames.last?.index ?? 0))
            }
            // cut the middle third
            let d = clip.duration.seconds
            var plan = try await EditPlan(segments: [CutSegment(source: video.url, start: RationalTime(value: Int64(d * 0.3 * 60000), timescale: 60000), end: RationalTime(value: Int64(d * 0.6 * 60000), timescale: 60000))]).snappedToFrames()
            plan.segments = plan.segments.filter { $0.sourceDuration.seconds > 0 }
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("slomo-cut.mov")
            try? FileManager.default.removeItem(at: out)
            let (notes, used) = try await CutExporter.exportAdaptive(plan: plan, destination: out, container: .mov, options: ExportOptions()) { _ in }
            let report = try await CutVerifier.verify(plan: plan, output: out, options: used) { _ in }
            log("cut verified: \(report.ok) \(report.failures.joined(separator: " | ")) notes: \(notes.joined(separator: " | "))")
            let result = try await ContentAnalyzer.analyze(out)
            log("cut result: " + ContentAnalyzer.summary(result).split(separator: "\n").prefix(3).joined(separator: "\n"))
        } catch { log("failed: \(error.localizedDescription)") }
    }

    static func run(library: PhotoLibrary, saveClips: Bool) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let log = docs.appendingPathComponent("verify.log")
        try? FileManager.default.removeItem(at: log)
        try? FileManager.default.removeItem(at: docs.appendingPathComponent("verify.done"))
        let work = docs.appendingPathComponent("verify")
        try? FileManager.default.removeItem(at: work)
        func write(_ text: String) {
            let line = text + "\n"
            if let handle = try? FileHandle(forWritingTo: log) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
            else { try? line.write(to: log, atomically: true, encoding: .utf8) }
        }
        write("verification run \(Date()) on \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let result = await VerifyScenarios.run(workDir: work, keepOutputs: CommandLine.arguments.contains("-keep")) { write($0) }
        if saveClips {
            for name in ["A1", "A2", "B"] {
                let url = work.appendingPathComponent("\(name).mov")
                if FileManager.default.fileExists(atPath: url.path) {
                    do { _ = try await library.saveVideo(at: url, like: nil); write("saved \(name) to Photos") } catch { write("could not save \(name): \(error)") }
                }
            }
        }
        write("RESULT pass \(result.pass) fail \(result.fail)")
        try? "done".write(to: docs.appendingPathComponent("verify.done"), atomically: true, encoding: .utf8)
    }
}
