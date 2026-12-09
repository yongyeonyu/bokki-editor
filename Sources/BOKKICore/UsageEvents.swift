import Foundation

/// Anonymous usage events (owner 2026-12-08/09, bridge PHG1208A01): the closed lists of what may leave the device, and
/// the filter every event passes before the PostHog SDK queues it. The SDK itself is linked into the app only
/// (`App/Sources/Analytics/EditorAnalytics.swift`); this file has no network code, so the engine tests can check the
/// rules and the CLI tools never send anything.
///
/// Never sent: video or picture content, project names, file names, paths or URLs, subtitle text, music titles,
/// location, contacts. Free text is replaced by a length bucket before it gets here.
public enum UsageEvents {
    public static let appName = "bokki-editor"
    public static let schema = 1

    /// The only event names that leave the device. Anything else, the SDK's own automatic events included, is dropped.
    public enum Event: String, CaseIterable, Sendable {
        case appOpen = "app_open"
        case screenView = "screen_view"
        case featureUsed = "feature_used"
        case perf
        case error
    }

    /// Screen names, never a view's type name.
    public enum Screen: String, CaseIterable, Sendable {
        case home, editor, timeline, settings, export
        case textEditor = "text_editor"
        case musicPicker = "music_picker"
    }

    /// `feature_used`: each feature with the actions it may report.
    public static let features: [String: Set<String>] = [
        "project": ["new", "open", "save", "close"],
        "import": ["videos", "from_photos"],
        "join": ["apply"],
        "cut": ["trim", "split", "delete"],
        "transition": ["add", "remove"],
        "text": ["add", "edit", "move"],
        "music": ["add", "remove", "volume_change"],
        "sound_effect": ["add"],
        "look": ["apply", "remove"],
        "undo": ["undo", "redo"],
        "export": ["start", "cancel", "finish", "fail"],
    ]

    public static let results: Set<String> = ["ok", "fail", "cancel"]

    /// Event properties the app may set. Every value is a number, a yes/no, or a word from a closed list or a bucket.
    public static let appKeys: Set<String> = [
        "app", "schema", "app_version", "build", "build_channel", "locale",
        "launch_ms", "is_first_open", "entry",
        "screen", "from_screen", "stay_ms",
        "feature", "action", "result", "value_bucket", "transition_kind",
        "size_bucket", "duration_bucket", "resolution", "container",
        "operation", "duration_ms",
        "error_domain", "error_code", "error_type",
    ]

    /// Properties the PostHog SDK adds itself that say nothing about the person or their files. Others it may add (the
    /// device's name, the screen it is on, the network) are dropped.
    public static let sdkKeys: Set<String> = [
        "$lib", "$lib_version", "$app_version", "$app_build", "$app_namespace", "$app_name",
        "$os_name", "$os_version", "$device_type", "$device_model", "$device_manufacturer", "$is_emulator",
        "$locale", "$timezone", "$session_id", "$process_person_profile",
    ]

    public static func allows(event name: String) -> Bool { Event(rawValue: name) != nil }

    /// What the SDK may send for this event, or `nil` to drop it: an event outside the list, a `feature_used` whose
    /// feature or action is not listed, or a screen not in the list. Unknown keys are removed; a string value that is
    /// long or looks like a path, URL or file name is removed too.
    public static func admit(event name: String, properties: [String: Any]) -> [String: Any]? {
        guard let event = Event(rawValue: name) else { return nil }
        var kept: [String: Any] = [:]
        for (key, value) in properties where appKeys.contains(key) || sdkKeys.contains(key) {
            if let text = value as? String {
                guard isPlainWord(text) else { continue }
                kept[key] = text
            } else if value is Bool || value is Int || value is Double || value is NSNumber {
                kept[key] = value
            }
        }
        switch event {
        case .featureUsed:
            guard let feature = kept["feature"] as? String, let action = kept["action"] as? String,
                  features[feature]?.contains(action) == true else { return nil }
            if let result = kept["result"] as? String, !results.contains(result) { return nil }
        case .screenView:
            guard let screen = kept["screen"] as? String, Screen(rawValue: screen) != nil else { return nil }
        case .appOpen, .perf, .error:
            break
        }
        return kept
    }

    /// A short value from a list or a bucket: letters, digits and `_ - . ~ + < > :` only, at most 40 characters. A path
    /// (`/`), a URL, a sentence (spaces) or a file name with a video or text extension does not pass.
    static func isPlainWord(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 40 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-.~+<>:"))
        guard text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        let lowered = text.lowercased()
        let fileEndings = [".mov", ".mp4", ".m4v", ".m4a", ".mp3", ".wav", ".aac", ".srt", ".txt", ".jpg", ".heic", ".png", ".json", ".finalier"]
        return !fileEndings.contains { lowered.hasSuffix($0) }
    }

    // MARK: Buckets

    public static func countBucket(_ count: Int) -> String {
        switch count {
        case ...0: return "0"
        case 1: return "1"
        case ...5: return "2-5"
        case ...20: return "6-20"
        default: return "21+"
        }
    }

    /// Subtitle length, never the text.
    public static func textLengthBucket(_ text: String) -> String {
        switch text.count {
        case 0: return "0"
        case ...10: return "1-10"
        case ...40: return "11-40"
        default: return "41+"
        }
    }

    public static func durationBucket(seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "unknown" }
        switch seconds {
        case ...10: return "~10s"
        case ...30: return "~30s"
        case ...60: return "~1m"
        case ...300: return "~5m"
        case ...900: return "~15m"
        default: return "15m+"
        }
    }

    public static func sizeBucket(bytes: Int64?) -> String {
        guard let bytes, bytes >= 0 else { return "unknown" }
        switch Double(bytes) / 1_000_000 {
        case ..<10: return "<10MB"
        case ..<100: return "<100MB"
        case ..<1000: return "<1GB"
        default: return "1GB+"
        }
    }

    /// Short edge, so an exact frame size never identifies a clip.
    public static func resolutionBucket(width: Int, height: Int) -> String {
        let short = min(abs(width), abs(height))
        switch short {
        case ...0: return "unknown"
        case ...480: return "sd"
        case ...720: return "720p"
        case ...1080: return "1080p"
        case ...1440: return "1440p"
        case ...2160: return "2160p"
        default: return "above_2160p"
        }
    }

    /// Domain, code and type only. `localizedDescription` can quote a file name, so it is never sent.
    public static func errorProperties(_ error: Error) -> [String: Any] {
        let ns = error as NSError
        return ["error_domain": ns.domain, "error_code": ns.code, "error_type": String(describing: type(of: error))]
    }

    /// The project token from Info.plist, or `nil` when the build has none (empty, or the unexpanded `$(…)`).
    public static func projectToken(from value: Any?) -> String? {
        guard let token = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty, !token.hasPrefix("$(") else { return nil }
        return token
    }
}

/// Where admitted events go. The app's sink hands them to PostHog; tests use `UsageRecorder`.
public protocol UsageSink: AnyObject {
    func capture(_ event: String, _ properties: [String: Any])
}

/// Keeps events in memory, for tests.
public final class UsageRecorder: UsageSink, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(String, [String: Any])] = []
    public init() {}
    public func capture(_ event: String, _ properties: [String: Any]) { lock.lock(); stored.append((event, properties)); lock.unlock() }
    public var events: [(name: String, properties: [String: Any])] { lock.lock(); defer { lock.unlock() }; return stored.map { ($0.0, $0.1) } }
}

/// The gate between the app and a sink: off until `start` gets a token outside XCTest, then every event goes through
/// `UsageEvents.admit` and a per-minute limit before the sink sees it.
public final class UsageReporter: @unchecked Sendable {
    public private(set) var isOn = false
    private var sink: UsageSink?
    private let lock = NSLock()
    private var recent: [Date] = []
    private let perMinute: Int
    public var common: [String: Any] = [:]

    public init(perMinute: Int = 120) { self.perMinute = perMinute }

    /// Turns reporting on when there is a token and this is not a test run. Returns whether it did.
    @discardableResult
    public func start(token: String?, underTest: Bool, sink: UsageSink) -> Bool {
        guard !underTest, token != nil else { isOn = false; self.sink = nil; return false }
        self.sink = sink; isOn = true; return true
    }

    /// Tests only: on with a recorder, whatever the token.
    public func startForTesting(sink: UsageSink) { self.sink = sink; isOn = true }

    public func send(_ event: UsageEvents.Event, _ properties: [String: Any] = [:], now: Date = Date()) {
        guard isOn, let sink else { return }
        if event != .appOpen && event != .screenView && !admitRate(now) { return }
        var all = common
        all.merge(properties) { _, new in new }
        guard let admitted = UsageEvents.admit(event: event.rawValue, properties: all) else { return }
        sink.capture(event.rawValue, admitted)
    }

    private func admitRate(_ now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        recent.removeAll { now.timeIntervalSince($0) >= 60 }
        guard recent.count < perMinute else { return false }
        recent.append(now); return true
    }
}
