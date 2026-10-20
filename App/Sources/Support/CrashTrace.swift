import Darwin
import Foundation
import MachO

/// Writes the call stack of a crash (Swift runtime trap, bad memory access, abort) to Documents/Logs/crash-last.txt from the
/// signal handler; the next launch moves it into app.log. The frames are addresses in the app: with the build's dSYM they
/// are turned into function names (`atos -o BOKKI.app.dSYM/... -l <load address>`). MetricKit adds the system's own report.
enum CrashTrace {
    private static var path: UnsafeMutablePointer<CChar>?
    private static var header = ""

    static var file: URL { AppLog.folder.appendingPathComponent("crash-last.txt") }

    static func install() {
        path = strdup(file.path)
        let slide = _dyld_get_image_vmaddr_slide(0)
        let base = UInt(bitPattern: _dyld_get_image_header(0))
        header = "load address 0x\(String(base, radix: 16)) slide 0x\(String(slide, radix: 16))\n"
        for sig in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] {
            signal(sig) { number in
                guard let path = CrashTrace.path else { _exit(1) }
                let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
                if fd >= 0 {
                    CrashTrace.header.withCString { _ = write(fd, $0, strlen($0)) }
                    let label = "signal \(number)\n"
                    label.withCString { _ = write(fd, $0, strlen($0)) }
                    var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
                    let count = backtrace(&frames, 64)
                    backtrace_symbols_fd(&frames, count, fd)
                    close(fd)
                }
                signal(number, SIG_DFL)
                raise(number)
            }
        }
    }

    /// The previous run's stack, if it crashed with one: copied into app.log and removed.
    static func collectPrevious() {
        guard let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty else { return }
        AppLog.shared.log("CRASH STACK of the previous session:\n" + text)
        try? FileManager.default.removeItem(at: file)
    }
}
