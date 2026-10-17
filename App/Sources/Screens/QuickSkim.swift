import AVFoundation
import BOKKICore
import Photos
import SwiftUI

/// A fast look through one video: the picture jumps ahead every moment in 10 s (or 30 s) steps, so a long clip
/// can be judged in seconds without playing it. Swipe or use the arrows to step by hand; Edit opens it.
struct QuickSkim: View {
    let library: PhotoLibrary
    let asset: PHAsset
    let onEdit: () -> Void
    let onClose: () -> Void

    @State private var player = AVPlayer()
    @State private var time = 0.0
    @State private var step = 10.0
    @State private var auto = true
    @State private var ready = false

    private var duration: Double { asset.duration }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(tr("Close", "닫기"), action: onClose).padding(.horizontal, 16).padding(.vertical, 9).tint(.primary).background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("closeSkim")
                Spacer()
                Text("\(formatDuration(time)) / \(formatDuration(duration))").font(.system(.subheadline, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Edit", "편집"), action: onEdit).fontWeight(.semibold).padding(.horizontal, 16).padding(.vertical, 9)
                    .foregroundStyle(Color.accentColor).background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("skimEdit")
            }
            .padding(.horizontal, 16).padding(.top, 8)

            ZStack {
                PlayerView(player: player)
                if !ready { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(12)
            .contentShape(Rectangle())
            .onTapGesture { auto.toggle() }
            .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                auto = false
                seek(by: value.translation.width < 0 ? step : -step)
            })

            // the position in the video, as a thin bar with the step marks
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.secondarySystemFill))
                    Capsule().fill(Color.accentColor).frame(width: max(4, geo.size.width * CGFloat(duration > 0 ? time / duration : 0)))
                }
            }
            .frame(height: 4).padding(.horizontal, 24)

            HStack(spacing: 18) {
                Button { auto = false; seek(by: -step) } label: { Image(systemName: "gobackward.\(Int(step))").font(.title2) }
                    .accessibilityLabel(tr("Back \(Int(step)) seconds", "\(Int(step))초 뒤로"))
                Button { auto.toggle() } label: { Image(systemName: auto ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44) }
                    .accessibilityLabel(auto ? tr("Pause skimming", "훑어보기 멈춤") : tr("Skim", "훑어보기"))
                Button { auto = false; seek(by: step) } label: { Image(systemName: "goforward.\(Int(step))").font(.title2) }
                    .accessibilityLabel(tr("Forward \(Int(step)) seconds", "\(Int(step))초 앞으로"))
                Spacer()
                Picker(tr("Step", "간격"), selection: $step) {
                    Text("10s").tag(10.0)
                    Text("30s").tag(30.0)
                }
                .pickerStyle(.segmented).frame(width: 120)
            }
            .tint(.primary)
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(Color(.systemBackground))
        .task { await load() }
        .task(id: auto) { await skim() }
        .onDisappear { player.pause(); player.replaceCurrentItem(with: nil) }
    }

    private func load() async {
        guard let video = try? await library.localVideo(for: asset) else { return }
        let item = AVPlayerItem(asset: video)
        player.replaceCurrentItem(with: item)
        player.isMuted = true
        await seek(to: 0)
        ready = true
    }

    /// Jumps ahead one step every 0.8 s while `auto` is on; stops at the end.
    private func skim() async {
        guard auto else { return }
        while auto, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard auto, !Task.isCancelled else { return }
            if time + step >= duration { auto = false; return }
            await seek(to: time + step)
        }
    }

    private func seek(by delta: Double) { Task { await seek(to: time + delta) } }

    private func seek(to t: Double) async {
        let clamped = min(max(t, 0), max(duration - 0.05, 0))
        time = clamped
        await player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.2, preferredTimescale: 600))
    }
}
