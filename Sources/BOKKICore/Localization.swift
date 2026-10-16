import Foundation

/// UI language shared by the engine (error and verification messages) and the app (menus).
/// English is the default. The app changes it from its Settings tab; the CLI honours `BOKKI_LANG=ko`.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case en
    case ko

    public var id: String { rawValue }
    /// Name shown in the language picker, always in its own language.
    public var displayName: String { self == .en ? "English" : "한국어" }
    public var locale: Locale { Locale(identifier: rawValue) }

    static let defaultsKey = "BOKKI.language"

    public static var current: AppLanguage {
        get {
            if let env = ProcessInfo.processInfo.environment["BOKKI_LANG"], let l = AppLanguage(rawValue: env) { return l }
            if let saved = UserDefaults.standard.string(forKey: defaultsKey), let l = AppLanguage(rawValue: saved) { return l }
            return .en
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

/// Picks the English or Korean text for the current language. Both versions sit side by side at the
/// call site so a string can never exist in only one language.
public func tr(_ english: String, _ korean: String) -> String {
    AppLanguage.current == .ko ? korean : english
}
