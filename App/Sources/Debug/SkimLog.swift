import Foundation
import os

/// Measurements of the grid's quick previews, written to Documents/skim.log when the app is launched with `-skimlog`
/// (read back from a Mac with devicectl). Nothing is written otherwise.
final class SkimLog: @unchecked Sendable {
    static let shared = SkimLog()
    static let enabled = CommandLine.arguments.contains("-skimlog")
    private let lock = NSLock()
    private let started = Date()
    private var active = 0
    private var monitor: Task<Void, Never>?

    private var url: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("skim.log") }

    func log(_ text: @autoclosure () -> String) {
        guard Self.enabled else { return }
        let line = String(format: "%7.2f  %@\n", Date().timeIntervalSince(started), text())
        lock.lock(); defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? Data(line.utf8).write(to: url) }
    }

    /// A preview player started / stopped; while any runs, memory and heat are logged every 2 s.
    func playerStarted() {
        guard Self.enabled else { return }
        lock.lock(); active += 1; let n = active; lock.unlock()
        log("players active: \(n)")
        if monitor == nil {
            monitor = Task.detached { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard let self else { return }
                    let thermal = ["nominal", "fair", "serious", "critical"][min(ProcessInfo.processInfo.thermalState.rawValue, 3)]
                    self.log(String(format: "monitor: active %d, free memory %.0f MB, thermal %@, lowPower %@", self.active, Double(os_proc_available_memory()) / 1_048_576, thermal, ProcessInfo.processInfo.isLowPowerModeEnabled ? "yes" : "no"))
                }
            }
        }
    }

    func playerStopped() {
        guard Self.enabled else { return }
        lock.lock(); active = max(active - 1, 0); let n = active; lock.unlock()
        log("players active: \(n)")
        if n == 0 { monitor?.cancel(); monitor = nil }
    }
}
