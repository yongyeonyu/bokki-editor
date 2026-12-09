import BOKKICore
import Foundation
import SwiftUI
#if canImport(PostHog)
import PostHog
#endif

/// Anonymous usage events to PostHog (owner 2026-12-08/09, bridge PHG1208A01; App/README.md "분석"). What may be sent
/// and the filter every event passes are in `UsageEvents` (BOKKICore, tested there); this file starts the SDK and gives the
/// app short calls. Off when the build has no project token (`PostHogAPIKey` in Info.plist, from App/Config), under
/// XCTest, and in UI-test runs (`-ui-test`), so tests never send anything.
@MainActor
enum EditorAnalytics {
    static let reporter = UsageReporter()
    private static var launchStartedAt = Date()
    private static var sentOpen = false
    private static var current: (screen: UsageEvents.Screen, since: Date)?

    /// From the app's `init`, once.
    static func start(bundle: Bundle = .main, process: ProcessInfo = .processInfo) {
        launchStartedAt = Date()
        let token = UsageEvents.projectToken(from: bundle.object(forInfoDictionaryKey: "PostHogAPIKey"))
        let underTest = process.environment["XCTestConfigurationFilePath"] != nil || process.arguments.contains("-ui-test")
        let host = UsageEvents.projectToken(from: bundle.object(forInfoDictionaryKey: "PostHogHost")) ?? "us.i.posthog.com"
        // the gate first: the SDK is set up only when reporting is really on
        guard let token, !underTest else {
            AppLog.shared.log("analytics off (\(token == nil ? "no project token" : "test run"))")
            return
        }
        reporter.start(token: token, underTest: false, sink: PostHogSink(token: token, host: "https://" + host))
        let info = bundle.infoDictionary ?? [:]
        reporter.common = [
            "app": UsageEvents.appName, "schema": UsageEvents.schema,
            "app_version": info["CFBundleShortVersionString"] as? String ?? "unknown",
            "build": info["CFBundleVersion"] as? String ?? "unknown",
            "build_channel": buildChannel,
            "locale": Locale.current.language.languageCode?.identifier ?? "unknown",
            "$process_person_profile": false,
        ]
        AppLog.shared.log("analytics on")
    }

    static var buildChannel: String {
        #if DEBUG
        return "debug"
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? "testflight" : "app_store"
        #endif
    }

    /// The first time the first screen appears: `app_open` with how long the launch took.
    static func appOpened() {
        guard !sentOpen else { return }
        sentOpen = true
        let key = "editor_analytics_opened_before"
        let first = !UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        reporter.send(.appOpen, ["launch_ms": ms(since: launchStartedAt), "is_first_open": first, "entry": "direct"])
    }

    static func screen(_ screen: UsageEvents.Screen) {
        let now = Date()
        let previous = current
        current = (screen, now)
        guard previous?.screen != screen else { return }
        reporter.send(.screenView, ["screen": screen.rawValue, "from_screen": previous?.screen.rawValue ?? "none",
                                    "stay_ms": previous.map { ms(since: $0.since, now: now) } ?? 0])
    }

    static func feature(_ feature: String, _ action: String, result: String = "ok", _ extra: [String: Any] = [:]) {
        var properties = extra
        properties["feature"] = feature; properties["action"] = action; properties["result"] = result
        reporter.send(.featureUsed, properties)
    }

    /// A failure the person sees. Domain, code and type only (`UsageEvents.errorProperties`).
    static func error(_ error: Error, feature: String) {
        var properties = UsageEvents.errorProperties(error)
        properties["feature"] = feature
        reporter.send(.error, properties)
    }

    static func perf(_ operation: String, since start: Date, result: String = "ok", _ extra: [String: Any] = [:]) {
        var properties = extra
        properties["operation"] = operation; properties["duration_ms"] = ms(since: start); properties["result"] = result
        reporter.send(.perf, properties)
    }

    private static func ms(since start: Date, now: Date = Date()) -> Int { Int((max(0, now.timeIntervalSince(start)) * 1000).rounded()) }
}

extension View {
    /// Sends `screen_view` when this screen appears, and for the screen under it (`back`) when it closes.
    func analyticsScreen(_ screen: UsageEvents.Screen, back: UsageEvents.Screen? = nil) -> some View {
        onAppear { EditorAnalytics.screen(screen) }
            .onDisappear { if let back { EditorAnalytics.screen(back) } }
    }
}

/// Hands admitted events to the PostHog SDK, started with everything automatic switched off.
final class PostHogSink: UsageSink {
    init(token: String, host: String) {
        #if canImport(PostHog)
        guard !token.isEmpty else { return }
        let config = PostHogConfig(projectToken: token, host: host)
        // No automatic screen, lifecycle, tap, exception, replay or feature-flag traffic; no person profile.
        config.captureScreenViews = false
        config.captureApplicationLifecycleEvents = false
        config.captureElementInteractions = false
        config.sessionReplay = false
        config.preloadFeatureFlags = false
        config.errorTrackingConfig.autoCapture = false
        config.personProfiles = .never
        // The last check: whatever the SDK is about to queue goes through the same closed lists again.
        config.setBeforeSend { event in
            guard let kept = UsageEvents.admit(event: event.event, properties: event.properties) else { return nil }
            event.properties = kept
            return event
        }
        PostHogSDK.shared.setup(config)
        #endif
    }

    func capture(_ event: String, _ properties: [String: Any]) {
        #if canImport(PostHog)
        PostHogSDK.shared.capture(event, properties: properties)
        #endif
    }
}
