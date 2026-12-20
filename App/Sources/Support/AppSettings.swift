import BOKKICore
import Foundation
import Observation

/// App-wide settings. The language choice is persisted here (the engine package owns no settings) and pushed
/// into `AppLanguage.current` so engine messages follow the same language as the menus.
@MainActor @Observable
final class AppSettings {
    enum LanguageChoice: String, CaseIterable, Identifiable {
        case system, en, ko
        var id: String { rawValue }
    }

    private static let languageKey = "BOKKI.language"
    static let followSceneKey = "BOKKI.followInsertedScene"
    static var followInsertedScene: Bool { UserDefaults.standard.object(forKey: followSceneKey) as? Bool ?? true }

    var languageChoice: LanguageChoice {
        // the whole app is rebuilt in the new language: the open edit is saved first (it reopens from there)
        willSet { NotificationCenter.default.post(name: .bokkiWillSwitchLanguage, object: nil) }
        didSet {
            UserDefaults.standard.set(languageChoice.rawValue, forKey: Self.languageKey)
            AppLanguage.current = language
        }
    }

    /// Deleted footage never stays hidden before a cut (privacy cut is always on; it is not a user choice).
    /// Videos of different formats are joined by re-encoding only the ones that differ.
    func exportOptions() -> ExportOptions {
        var options = ExportOptions(privacyCut: true, conformJoins: true, joinFade: smoothJoins ? 0.008 : 0)
        options.requireCleanCuts = true
        return options
    }

    private static let smoothKey = "BOKKI.smoothJoins"
    /// Very short sound fades at cut joins against clicks (re-encodes the sound at those joins), off by default.
    var smoothJoins: Bool { didSet { UserDefaults.standard.set(smoothJoins, forKey: Self.smoothKey) } }

    private static let hintsKey = "BOKKI.showHints"
    /// The line of guidance above the editor's tools (docs/UX-MODEL.md). On until it is turned off in Settings.
    var showHints: Bool { didSet { UserDefaults.standard.set(showHints, forKey: Self.hintsKey) } }

    /// The language actually in use.
    var language: AppLanguage {
        switch languageChoice {
        case .system: AppLanguage.deviceDefault
        case .en: .en
        case .ko: .ko
        }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.languageKey).flatMap(LanguageChoice.init(rawValue:))
        languageChoice = saved ?? .system
        smoothJoins = UserDefaults.standard.bool(forKey: Self.smoothKey)
        showHints = UserDefaults.standard.object(forKey: Self.hintsKey) as? Bool ?? true
        // Debug: `-lang en|ko` forces a language for this launch without saving it.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-lang"), i + 1 < args.count, let forced = LanguageChoice(rawValue: args[i + 1]) {
            languageChoice = forced
        }
        AppLanguage.current = language
    }
}

extension Notification.Name {
    /// Posted just before the app language changes and the root view is rebuilt.
    static let bokkiWillSwitchLanguage = Notification.Name("bokkiWillSwitchLanguage")
}
