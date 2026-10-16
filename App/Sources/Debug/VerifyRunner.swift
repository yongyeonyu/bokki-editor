import BOKKIVerifyKit
import Foundation
import Photos

/// `-verifyrun`: builds the verification clips on the device and runs every cut/join/volume/speed scenario on them,
/// checking frames and sound independently of the engine's verifier. Writes `Documents/verify.log`.
/// `-verifysave` additionally adds the three source clips to the Photos library so they can be tried by hand.
@MainActor
enum VerifyRunner {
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
