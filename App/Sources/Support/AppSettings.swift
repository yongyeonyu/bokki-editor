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
    private static let privacyCutKey = "BOKKI.privacyCut"

    var languageChoice: LanguageChoice {
        didSet {
            UserDefaults.standard.set(languageChoice.rawValue, forKey: Self.languageKey)
            AppLanguage.current = language
        }
    }

    /// Remove the deleted footage that would otherwise stay hidden before each cut (default on).
    var privacyCut: Bool {
        didSet { UserDefaults.standard.set(privacyCut, forKey: Self.privacyCutKey) }
    }

    /// `pro` unlocks re-encoded joins; without it such joins are refused by the engine as well.
    func exportOptions(pro: Bool) -> ExportOptions { ExportOptions(privacyCut: privacyCut, conformJoins: pro) }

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
        privacyCut = UserDefaults.standard.object(forKey: Self.privacyCutKey) as? Bool ?? true
        // Debug: `-lang en|ko` forces a language for this launch without saving it.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-lang"), i + 1 < args.count, let forced = LanguageChoice(rawValue: args[i + 1]) {
            languageChoice = forced
        }
        AppLanguage.current = language
    }
}
