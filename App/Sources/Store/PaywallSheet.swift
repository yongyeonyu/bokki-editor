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
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "sparkles").font(.system(size: 40)).foregroundStyle(Color.accentColor)
                    Text(tr("BOKKI Editor Pro", "BOKKI Editor Pro")).font(.title2).fontWeight(.bold)
                    Text(feature == .trialEnded
                         ? tr("Your 7-day free trial has ended. Unlock BOKKI Editor once to keep editing.", "7일 무료체험이 끝났습니다. 한 번만 결제하면 계속 편집할 수 있습니다.")
                         : tr("\(feature.title) needs BOKKI Editor Pro.", "\(feature.title)에는 BOKKI Editor Pro가 필요합니다."))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 10) {
                        row("scissors", tr("Frame-accurate lossless cuts, verified against the original", "원본과 대조해 검증하는 프레임 단위 무손실 컷"))
                        row("rectangle.stack", tr("Join videos, even with different size or frame rate", "크기·프레임레이트가 달라도 영상 이어붙이기"))
                        row("speedometer", tr("Speed from 0.25× to 16×, pitch preserved", "0.25배~16배 속도 (음높이 유지)"))
                        row("speaker.wave.2", tr("Volume and mute for each part", "구간별 볼륨·음소거"))
                    }
                    Text(tr("One-time purchase. No subscription. Your videos never leave this device.", "한 번만 결제합니다. 구독이 아닙니다. 영상은 이 기기를 벗어나지 않습니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let message = pro.message { Text(message).font(.footnote).foregroundStyle(.orange) }
                    Button {
                        Task { await pro.purchase(); if pro.isPro { dismiss() } }
                    } label: {
                        HStack { if pro.isWorking { ProgressView() } ; Text(pro.product.map { tr("Unlock for \($0.displayPrice)", "\($0.displayPrice)에 잠금 해제") } ?? tr("Unlock", "잠금 해제")) }
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pro.isWorking)
                    .accessibilityIdentifier("buyPro")
                    Button(tr("Restore purchase", "구매 복원")) { Task { await pro.restore(); if pro.isPro { dismiss() } } }
                        .frame(maxWidth: .infinity).disabled(pro.isWorking)
                }
                .padding(24)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Not now", "나중에")) { dismiss() } } }
            .onChange(of: pro.isPro) { _, unlocked in if unlocked { dismiss() } }
        }
        .presentationDetents([.large])
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 26) }
    }
}
