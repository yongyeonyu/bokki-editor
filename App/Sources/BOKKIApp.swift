import SwiftUI

@main
struct BOKKIApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings()
    @State private var library = PhotoLibrary()
    @State private var store = ProjectStore()
    @State private var pro = ProStore()
    @State private var spikeLog = SpikeLog()
    @State private var diagnostic = AssetDiagnostic()
    @State private var importProbe = ImportProbeRunner()

    var body: some Scene {
        WindowGroup {
            if CommandLine.arguments.contains("-spike") {
                ScrollView { Text(spikeLog.text).font(.system(size: 10, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .task { await Spike(log: spikeLog).run() }
            } else if CommandLine.arguments.contains("-diag") {
                ScrollView { Text(diagnostic.log).font(.system(size: 10, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .task { await diagnostic.run() }
            } else if let index = CommandLine.arguments.firstIndex(of: "-import-probe"), CommandLine.arguments.count > index + 1 {
                ScrollView { Text(importProbe.text).font(.system(size: 10, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .task { await importProbe.run(path: CommandLine.arguments[index + 1]) }
            } else if CommandLine.arguments.contains("-design-system") {
                // the living style guide, for screenshots and for checking a token change
                DesignSystemView(initialSection: CommandLine.arguments.drop(while: { $0 != "-design-system" }).dropFirst().first)
            } else {
                RootView(library: library, store: store)
                    .task {
                        // after a crash the log (with the call stack and the projects) goes to iCloud Drive by itself, once the app is up
                        guard AppLog.shared.previousSessionCrashed else { return }
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        await CloudFolder().uploadLogs()
                    }
                    .environment(library)
                    .environment(store)
                    .environment(settings)
                    .environment(pro)
                    .environment(\.locale, settings.language.locale)
                    .id(settings.language)
            }
        }
    }
}
