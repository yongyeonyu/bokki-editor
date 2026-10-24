import BOKKICore
import SwiftUI

/// Shown at the moment a Pro feature is used. Lists what Pro adds; one purchase, no subscription.
struct PaywallSheet: View {
    let feature: ProStore.Feature
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BKSpacing.lg) {
                    Image(systemName: "sparkles").font(BKFont.hero).foregroundStyle(BKColor.brand)
                    BKSheetTitle(title: tr("BOKKI Editor Pro", "BOKKI Editor Pro"),
                                 subtitle: feature == .trialEnded
                                 ? tr("Your 7-day free trial has ended. Unlock BOKKI Editor once to keep editing.", "7일 무료체험이 끝났습니다. 한 번만 결제하면 계속 편집할 수 있습니다.")
                                 : tr("\(feature.title) needs BOKKI Editor Pro.", "\(feature.title)에는 BOKKI Editor Pro가 필요합니다."))
                    VStack(alignment: .leading, spacing: BKSpacing.sm) {
                        BKFeatureRow(systemImage: "scissors", text: tr("Frame-accurate lossless cuts, verified against the original", "원본과 대조해 검증하는 프레임 단위 무손실 컷"))
                        BKFeatureRow(systemImage: "rectangle.stack", text: tr("Join videos, even with different size or frame rate", "크기·프레임레이트가 달라도 영상 이어붙이기"))
                        BKFeatureRow(systemImage: "speedometer", text: tr("Speed from 0.25× to 16×, pitch preserved", "0.25배~16배 속도 (음높이 유지)"))
                        BKFeatureRow(systemImage: "speaker.wave.2", text: tr("Volume and mute for each part", "구간별 볼륨·음소거"))
                    }
                    BKSectionFooter(text: tr("One-time purchase. No subscription. Your videos never leave this device.", "한 번만 결제합니다. 구독이 아닙니다. 영상은 이 기기를 벗어나지 않습니다."))
                    if let message = pro.message { Text(message).font(BKFont.caption).foregroundStyle(BKColor.warning) }
                    BKPrimaryButton(title: pro.product.map { tr("Unlock for \($0.displayPrice)", "\($0.displayPrice)에 잠금 해제") } ?? tr("Unlock", "잠금 해제"),
                                    isLoading: pro.isWorking, accessibilityID: "buyPro") {
                        Task { await pro.purchase(); if pro.isPro { dismiss() } }
                    }
                    BKSecondaryButton(title: tr("Restore purchase", "구매 복원"), isEnabled: !pro.isWorking) {
                        Task { await pro.restore(); if pro.isPro { dismiss() } }
                    }
                }
                .padding(BKLayout.sheetPadding)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Not now", "나중에")) { dismiss() } } }
            .onChange(of: pro.isPro) { _, unlocked in if unlocked { dismiss() } }
        }
        .presentationDetents([.large])
    }
}
