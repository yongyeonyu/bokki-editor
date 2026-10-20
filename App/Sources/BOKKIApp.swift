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

    var body: some Scene {
        WindowGroup {
            if CommandLine.arguments.contains("-spike") {
                ScrollView { Text(spikeLog.text).font(.system(size: 10, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .task { await Spike(log: spikeLog).run() }
            } else if CommandLine.arguments.contains("-diag") {
                ScrollView { Text(diagnostic.log).font(.system(size: 10, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .task { await diagnostic.run() }
            } else {
                RootView(library: library, store: store)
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
