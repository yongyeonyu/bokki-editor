import BOKKICore
import SwiftUI
import UIKit

/// "Send the log": the app log as one text file in the system share sheet (Mail, Messages, AirDrop, Files…). Nothing
/// leaves the device unless the person picks where it goes. (Anonymous usage events are separate: `EditorAnalytics`.)
extension AppLog {
    /// The device and build, then the previous and the current log, in one file in the temporary folder.
    @MainActor static func makeShareFile() -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("log-share", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("BOKKI-Editor-log-\(stamp).txt")
        var text = "\(environmentSummary)\n\n"
        for name in ["app.old.log", "app.log"] {
            if let part = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) { text += part }
        }
        do { try text.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }

    /// The error with its domain, code and underlying errors: `localizedDescription` alone hides what AVFoundation said.
    static func describe(_ error: Error) -> String {
        var parts: [String] = []
        var current: NSError? = error as NSError
        while let e = current, parts.count < 4 {
            var line = "\(e.domain) \(e.code): \(e.localizedDescription)"
            if let reason = e.localizedFailureReason { line += " (\(reason))" }
            parts.append(line)
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return parts.joined(separator: " ← ")
    }
}

/// The system share sheet for one file.
struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A button that opens the share sheet with the app log.
struct SendLogButton: View {
    var title = tr("Send the log", "로그 보내기")
    /// Off in a list of plain text rows (Settings), where an icon would stand out.
    var showsIcon = true
    @State private var url: URL?

    var body: some View {
        Button {
            url = AppLog.makeShareFile()
        } label: {
            if showsIcon { Label(title, systemImage: "square.and.arrow.up") } else { Text(title) }
        }
        .accessibilityIdentifier("sendLog")
        .logShareSheet($url)
    }
}

extension View {
    /// Shows the share sheet while `url` is set; the file is deleted when it closes.
    func logShareSheet(_ url: Binding<URL?>) -> some View {
        sheet(isPresented: Binding(get: { url.wrappedValue != nil }, set: { shown in
            if !shown, let file = url.wrappedValue { try? FileManager.default.removeItem(at: file); url.wrappedValue = nil }
        })) {
            if let file = url.wrappedValue { ActivityView(url: file).presentationDetents([.medium, .large]) }
        }
    }
}
