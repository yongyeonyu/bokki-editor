import BOKKICore
import SwiftUI

// MARK: - Timelapse panel

/// Turns the selected cut into a timelapse with two choices: how often a picture is taken from the footage, and how many
/// pictures a second the result plays. It says how long the result will be and whether it is made by copying key frames
/// (fast, no quality loss) or re-encoded.
struct TimelapsePanel: View {
    let cut: Cut
    /// The footage's frame rate (the default result rate is the offered one nearest to it).
    let sourceFPS: Double
    /// True: made by copying key frames; false: re-encoded; nil: not known yet.
    let isLossless: (Timelapse) -> Bool?
    let apply: (Timelapse?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var interval: Double
    @State private var fps: Int

    init(cut: Cut, sourceFPS: Double, isLossless: @escaping (Timelapse) -> Bool?, apply: @escaping (Timelapse?) -> Void) {
        self.cut = cut
        self.sourceFPS = sourceFPS
        self.isLossless = isLossless
        self.apply = apply
        _interval = State(initialValue: cut.timelapse?.interval.seconds ?? 1)
        _fps = State(initialValue: cut.timelapse?.fps ?? Timelapse.rate(nearest: sourceFPS))
    }

    private var chosen: Timelapse { Timelapse(seconds: interval, fps: fps) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.08))
            VStack(alignment: .leading, spacing: 14) {
                section(tr("Take a picture every", "몇 초마다 한 장")) {
                    ForEach(Timelapse.intervals, id: \.self) { value in
                        choice(intervalTitle(value), selected: abs(interval - value) < 1e-9, id: "tlInterval-\(value.formatted())") { interval = value }
                    }
                }
                section(tr("Pictures a second", "초당 장수")) {
                    ForEach(Timelapse.rates, id: \.self) { rate in
                        choice("\(rate)", selected: fps == rate, id: "tlRate-\(rate)") { fps = rate }
                    }
                }
                summary
                Text(tr("The cut's own sound is turned off. Subtitles on it shrink with it; music stays as it is.",
                        "이 컷의 원래 소리는 꺼집니다. 컷 위의 자막은 같이 줄어들고, 음악은 그대로입니다."))
                    .font(.footnote).foregroundStyle(.secondary)
                if cut.timelapse != nil {
                    Button(tr("Remove timelapse", "타임랩스 해제"), role: .destructive) { apply(nil); dismiss() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("tlRemove")
                }
            }
            .padding(.horizontal, 16).padding(.top, 12)
            Spacer(minLength: 0)
        }
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            Button(tr("Cancel", "취소")) { dismiss() }.foregroundStyle(.secondary)
            Spacer()
            Text(tr("Timelapse", "타임랩스")).font(.headline)
            Spacer()
            Button(tr("Apply", "적용")) { apply(chosen); dismiss() }
                .fontWeight(.semibold).foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("tlApply")
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    /// "1:00:00 → 2:00 · 30× faster" and how it will be made.
    private var summary: some View {
        let from = cut.duration.seconds, to = chosen.timelineDuration(sourceDuration: cut.duration).seconds
        let lossless = isLossless(chosen)
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(formatLength(from)) → \(formatLength(to))  ·  " + String(format: tr("%@× faster", "%@배 빠르게"), chosen.ratio.formatted(.number.precision(.fractionLength(0...1)))))
                .font(.body.monospacedDigit().weight(.semibold))
                .accessibilityIdentifier("tlSummary")
            Label(lossless == true ? tr("Key frames used as they are: fast, no quality loss", "키프레임을 그대로 써서 빠르고 화질 손실이 없습니다")
                  : lossless == false ? tr("Re-encoded (takes a little longer)", "다시 인코딩합니다 (조금 더 걸립니다)")
                  : tr("Checking the video…", "영상을 확인하는 중…"),
                  systemImage: lossless == true ? "bolt.fill" : "gearshape")
                .font(.footnote).foregroundStyle(lossless == true ? Color.green : Color.secondary)
                .accessibilityIdentifier("tlMethod")
        }
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { content() }
            }
        }
    }

    private func choice(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.monospacedDigit())
                .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 36)
                .background(selected ? BKColor.brandFill : Color.white.opacity(0.1), in: Capsule())
                .foregroundStyle(selected ? BKColor.onBrand : Color.white)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func intervalTitle(_ seconds: Double) -> String {
        seconds >= 60 ? String(format: tr("%g min", "%g분"), seconds / 60) : String(format: tr("%g s", "%g초"), seconds)
    }

    /// 2:00, or 1:00:00 past an hour.
    private func formatLength(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        if seconds < 10 { return String(format: tr("%.1f s", "%.1f초"), seconds) }
        return formatDuration(seconds)
    }
}
