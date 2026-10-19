import Foundation
import UIKit

/// A small always-on event log (Documents/Logs/app.log): preview failures, export results and verification failures.
/// It holds no file names or photo identifiers; it stays on the device until the person uploads it from Settings.
final class AppLog: @unchecked Sendable {
    static let shared = AppLog()
    private let lock = NSLock()
    private let limit = 512 * 1024

    static var folder: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private var url: URL { Self.folder.appendingPathComponent("app.log") }

    func log(_ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(text)\n"
        lock.lock(); defer { lock.unlock() }
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int, size > limit {
            let old = Self.folder.appendingPathComponent("app.old.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
        }
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? Data(line.utf8).write(to: url) }
    }

    /// Device and build, written at the top of every upload.
    @MainActor static var environmentSummary: String {
        let info = Bundle.main.infoDictionary
        let thermal = ["nominal", "fair", "serious", "critical"][min(ProcessInfo.processInfo.thermalState.rawValue, 3)]
        return "BOKKI Editor \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?")), "
            + "\(UIDevice.current.model) iOS \(UIDevice.current.systemVersion), thermal \(thermal)"
    }
}
