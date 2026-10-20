import Foundation
import UIKit
import os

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

    /// Called once at launch: notes a previous session that never closed cleanly (crash, kill, out of memory), installs
    /// handlers for uncaught exceptions, and records the device and build. `markClosed` is called when the app goes to the
    /// background or ends.
    /// True when the last session ended without closing (crash, forced quit, out of memory). The editor then skips restoring the
    /// edit that was open, so a project that makes the app crash can't trap it in a crash loop on every launch.
    private(set) var previousSessionCrashed = false

    func startSession() {
        let marker = Self.folder.appendingPathComponent("session.running")
        if FileManager.default.fileExists(atPath: marker.path) {
            previousSessionCrashed = true
            log("PREVIOUS SESSION ENDED UNEXPECTEDLY (crash, forced quit or out of memory) — marker from \((try? String(contentsOf: marker, encoding: .utf8)) ?? "?")")
        }
        try? "\(ISO8601DateFormatter().string(from: Date()))".write(to: marker, atomically: true, encoding: .utf8)
        CrashTrace.collectPrevious()
        CrashTrace.install()
        NSSetUncaughtExceptionHandler { exception in
            AppLog.shared.log("UNCAUGHT EXCEPTION \(exception.name.rawValue): \(exception.reason ?? "?")\n\(exception.callStackSymbols.prefix(25).joined(separator: "\n"))")
        }
        Task { @MainActor in
            AppLog.shared.log("launch: \(AppLog.environmentSummary), free memory \(Int(Double(os_proc_available_memory()) / 1_048_576)) MB, low power \(ProcessInfo.processInfo.isLowPowerModeEnabled)")
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            AppLog.shared.log("MEMORY WARNING, free \(Int(Double(os_proc_available_memory()) / 1_048_576)) MB")
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            AppLog.shared.log("went to background")
            AppLog.shared.markClosed()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
            AppLog.shared.log("came to foreground")
            try? "\(ISO8601DateFormatter().string(from: Date()))".write(to: Self.folder.appendingPathComponent("session.running"), atomically: true, encoding: .utf8)
        }
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
            AppLog.shared.log("thermal state \(ProcessInfo.processInfo.thermalState.rawValue) (0 nominal … 3 critical)")
        }
    }

    /// A step marker with the free memory, written straight away: after a crash the last one shows where it happened.
    func crumb(_ text: String) {
        log("· \(text) [free \(Int(Double(os_proc_available_memory()) / 1_048_576)) MB]")
    }

    func markClosed() { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("session.running")) }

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
