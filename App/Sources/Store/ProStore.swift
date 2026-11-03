import BOKKICore
import Foundation
import Observation
import StoreKit

/// Access to BOKKI Editor: every feature is free for 7 days from the first install, then a single one-time purchase
/// ("BOKKI Editor Pro", non-consumable) unlocks the app for good. There is no free tier after the trial.
/// The trial start is the earlier of the App Store's original purchase date for this Apple ID (survives reinstalling)
/// and a date kept in the Keychain (works offline on the very first launch).
@MainActor @Observable
final class ProStore {
    static let productID = "com.bokki.editor.pro"

    /// What a locked feature is called in the paywall.
    enum Feature: String, Identifiable {
        case joins, speedVolume, reencode, finalier, multitrack, trialEnded
        var id: String { rawValue }
        var title: String {
            switch self {
            case .joins: tr("Join videos", "영상 이어붙이기")
            case .speedVolume: tr("Speed and volume", "속도와 볼륨")
            case .reencode: tr("Re-encoded export", "재인코딩 내보내기")
            case .finalier: tr("FINALiER projects", "FINALiER 프로젝트")
            case .multitrack: tr("Multi-track editing", "다중 트랙 편집")
            case .trialEnded: tr("Editing", "편집")
            }
        }
    }

    static let trialLength: TimeInterval = 7 * 24 * 3600

    private(set) var isPro = false
    /// When the free trial began (nil until known).
    private(set) var trialStart: Date?
    private var debugTrialExpired = false
    /// Debug only: `-trial-days=N` replaces the trial length, so the paywall can be reached (`0`) or pushed a month
    /// away (`30`) without waiting a week. A Release build ignores it — the App Store trial is seven days, and the
    /// store text, the site and the review notes all say seven.
    @ObservationIgnored private var debugTrialLength: TimeInterval?

    var trialEnd: Date? { trialStart.map { $0.addingTimeInterval(debugTrialLength ?? Self.trialLength) } }
    var isTrialActive: Bool { !debugTrialExpired && (trialEnd.map { $0 > Date() } ?? true) }
    /// Whole days left in the trial (rounded up), 0 when it has ended.
    var trialDaysLeft: Int { guard let end = trialEnd, isTrialActive else { return 0 }; return max(1, Int((end.timeIntervalSinceNow / 86_400).rounded(.up))) }
    /// Everything is available while the trial runs or after the purchase.
    var hasAccess: Bool { isPro || isTrialActive }
    private(set) var product: Product?
    private(set) var isWorking = false
    var message: String?
    @ObservationIgnored private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        // Development builds are Pro, so the features can be worked on; `-free` shows the free version and the paywall.
        isPro = !CommandLine.arguments.contains("-free")
        if CommandLine.arguments.contains("-pro") { isPro = true }
        if CommandLine.arguments.contains("-trial-expired") { debugTrialExpired = true }
        // `-trial-days=N` (0 = ended, 30 = a month of testing). `-trial-expired` is the blunt version of `-trial-days=0`.
        if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("-trial-days=") }),
           let days = Double(argument.dropFirst("-trial-days=".count)), days.isFinite, days >= 0 {
            debugTrialLength = days * 24 * 3600
        }
        #endif
        #if TESTFLIGHT_PRO
        // Only `tools/testflight.sh --test-pro` defines this, for a TestFlight build that is never attached to a version.
        // The script reads this log line back out of the IPA and refuses an ordinary build that carries it.
        isPro = true
        AppLog.shared.log("TESTFLIGHT_PRO: test-only build, Pro is on")
        #endif
        // A release build starts locked and unlocks on its own: `isTrialActive` is true while the trial runs (a fresh
        // install has no start date yet) and `refresh()` grants the purchase from StoreKit. The temporary "every build is
        // Pro" line that shipped in builds 35–74 is gone — see docs/store/release-checklist.md.
        trialStart = TrialClock.keychainFirstLaunch()
        updates = Task { [weak self] in
            for await result in Transaction.updates { await self?.handle(result) }
        }
        Task { await refresh() }
    }

    deinit { updates?.cancel() }

    /// Loads the product and checks the current entitlements (works offline from StoreKit's cache).
    func refresh() async {
        if case .verified(let appTransaction) = try? await AppTransaction.shared {
            trialStart = [trialStart, appTransaction.originalPurchaseDate].compactMap { $0 }.min()
        }
        do { product = try await Product.products(for: [Self.productID]).first } catch { message = error.localizedDescription }
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == Self.productID, t.revocationDate == nil { grant() }
        }
    }

    func purchase() async {
        guard let product else { message = tr("The purchase isn't available right now. Please try again later.", "지금은 구매할 수 없습니다. 잠시 후 다시 시도해 주세요."); return }
        isWorking = true
        defer { isWorking = false }
        do {
            switch try await product.purchase() {
            case .success(let result): await handle(result)
            case .pending: message = tr("The purchase is waiting for approval.", "구매 승인을 기다리고 있습니다.")
            case .userCancelled: break
            @unknown default: break
            }
        } catch { message = error.localizedDescription }
    }

    func restore() async {
        isWorking = true
        defer { isWorking = false }
        do { try await AppStore.sync() } catch { message = error.localizedDescription }
        await refresh()
        if !isPro { message = tr("No earlier purchase was found for this Apple ID.", "이 Apple ID의 이전 구매 내역을 찾지 못했습니다.") }
    }

    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else { message = tr("The purchase couldn't be verified.", "구매를 확인하지 못했습니다."); return }
        if transaction.productID == Self.productID { if transaction.revocationDate == nil { grant() } else { isPro = false } }
        await transaction.finish()
    }

    private func grant() { isPro = true }
}

/// First-launch date in the Keychain: it survives deleting and reinstalling the app on the same device.
enum TrialClock {
    private static let account = "firstLaunch"
    private static let service = "com.bokki.editor.trial"

    static func keychainFirstLaunch() -> Date {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
           let text = String(data: data, encoding: .utf8), let seconds = TimeInterval(text) { return Date(timeIntervalSince1970: seconds) }
        let now = Date()
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                  kSecValueData as String: Data(String(now.timeIntervalSince1970).utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(add as CFDictionary, nil)
        return now
    }
}
