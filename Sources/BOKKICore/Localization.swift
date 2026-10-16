import Foundation

/// UI language of the engine's user-facing text (errors, compatibility reasons, verification findings).
///
/// The engine owns no settings: it starts with the device language (Korean device -> Korean, anything else ->
/// English; the CLI honours `BOKKI_LANG=ko|en`). An app that has its own language setting assigns
/// `AppLanguage.current` at launch and whenever the user changes it, and persists the choice itself.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case en
    case ko

    public var id: String { rawValue }
    /// Name shown in a language picker, always in its own language.
    public var displayName: String { self == .en ? "English" : "한국어" }
    public var locale: Locale { Locale(identifier: rawValue) }

    /// The language to use when nothing has been chosen.
    public static var deviceDefault: AppLanguage {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") == true ? .ko : .en
    }

    public nonisolated(unsafe) static var current: AppLanguage = {
        if let env = ProcessInfo.processInfo.environment["BOKKI_LANG"], let l = AppLanguage(rawValue: env) { return l }
        return deviceDefault
    }()
}

/// Picks the English or Korean text for the current language. Both versions sit side by side at the
/// call site so a string can never exist in only one language.
public func tr(_ english: String, _ korean: String) -> String {
    AppLanguage.current == .ko ? korean : english
}

/// Stage trace for diagnosing failures; silent unless `BOKKI_DEBUG` is set in the environment.
func debugLog(_ message: @autoclosure () -> String) {
    if ProcessInfo.processInfo.environment["BOKKI_DEBUG"] != nil { FileHandle.standardError.write(Data(("[bokki] " + message() + "\n").utf8)) }
}
