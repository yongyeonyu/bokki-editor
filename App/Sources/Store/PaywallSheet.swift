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
                    Text(tr("\(feature.title) is part of Pro. Cutting one video without re-encoding stays free.", "\(feature.title)은(는) Pro 기능입니다. 영상 한 개를 재인코딩 없이 자르는 기능은 계속 무료입니다."))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 10) {
                        row("rectangle.stack", tr("Join videos, even with different size or frame rate", "크기·프레임레이트가 달라도 영상 이어붙이기"))
                        row("speedometer", tr("Speed from 0.25× to 16×, pitch preserved", "0.25배~16배 속도 (음높이 유지)"))
                        row("speaker.wave.2", tr("Volume and mute for each part", "구간별 볼륨·음소거"))
                        row("arrow.triangle.2.circlepath", tr("Re-encode instead when a lossless copy can't be verified", "무손실 검증이 안 될 때 재인코딩으로 대체"))
                    }
                    Text(tr("One-time purchase. No subscription. Your videos never leave this device.", "한 번만 결제합니다. 구독이 아닙니다. 영상은 이 기기를 벗어나지 않습니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let message = pro.message { Text(message).font(.footnote).foregroundStyle(.orange) }
                    Button {
                        Task { await pro.purchase(); if pro.isPro { dismiss() } }
                    } label: {
                        HStack { if pro.isWorking { ProgressView() } ; Text(pro.product.map { tr("Unlock Pro · \($0.displayPrice)", "Pro 잠금 해제 · \($0.displayPrice)") } ?? tr("Unlock Pro", "Pro 잠금 해제")) }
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
