import BOKKICore
import Foundation
import Observation
import StoreKit

/// The one-time "BOKKI Editor Pro" purchase (non-consumable). Free: lossless cuts of a single video, privacy cut,
/// frame step, undo/redo. Pro: joining videos, speed, volume, and any re-encoded result.
@MainActor @Observable
final class ProStore {
    static let productID = "com.bokki.editor.pro"

    /// What a locked feature is called in the paywall.
    enum Feature: String, Identifiable {
        case joins, speedVolume, reencode
        var id: String { rawValue }
        var title: String {
            switch self {
            case .joins: tr("Join videos", "영상 이어붙이기")
            case .speedVolume: tr("Speed and volume", "속도와 볼륨")
            case .reencode: tr("Re-encoded export", "재인코딩 내보내기")
            }
        }
    }

    private(set) var isPro = false
    private(set) var product: Product?
    private(set) var isWorking = false
    var message: String?
    @ObservationIgnored private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        // Test builds only: `-pro` unlocks everything without a purchase.
        if CommandLine.arguments.contains("-pro") { isPro = true }
        #endif
        updates = Task { [weak self] in
            for await result in Transaction.updates { await self?.handle(result) }
        }
        Task { await refresh() }
    }

    deinit { updates?.cancel() }

    /// Loads the product and checks the current entitlements (works offline from StoreKit's cache).
    func refresh() async {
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
