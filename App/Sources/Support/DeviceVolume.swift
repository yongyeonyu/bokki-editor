import AVFoundation
import BOKKICore
import MediaPlayer
import SwiftUI
import UIKit

/// The device's media volume. It is read from the audio session (so the hardware buttons move the bar) and set through the
/// slider of a hidden `MPVolumeView`, the only public way to move the system volume.
@MainActor @Observable
final class DeviceVolume {
    var value: Float = AVAudioSession.sharedInstance().outputVolume
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored fileprivate weak var slider: UISlider?

    init() {
        // AppDelegate activates playback. Observing the volume should not reactivate it on each view init.
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let volume = change.newValue else { return }
            Task { @MainActor in self?.value = volume }
        }
    }

    func set(_ volume: Float) {
        value = volume
        slider?.setValue(volume, animated: false)
        slider?.sendActions(for: .valueChanged)
    }
}

/// An invisible `MPVolumeView`: it has to be in the view hierarchy for its slider to change the system volume (and it keeps the
/// system volume overlay from covering the editor while the bar is dragged).
struct HiddenVolumeView: UIViewRepresentable {
    let volume: DeviceVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.alpha = 0.011
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        volume.slider = view.subviews.compactMap { $0 as? UISlider }.first
    }
}

/// A vertical bar at the side of the preview: drag it to set the device volume; the speaker on top mutes the preview.
struct VolumeBar: View {
    let volume: DeviceVolume
    @Binding var muted: Bool
    var height: CGFloat = 170
    /// The bar is shown only while it is being used: a tap on the speaker opens it, it closes by itself a few seconds later.
    @State private var expanded = false
    @State private var hideTask: Task<Void, Never>?

    private func keepOpen() {
        expanded = true
        hideTask?.cancel()
        hideTask = Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { expanded = false } } }
    }

    private var symbol: String {
        if muted || volume.value <= 0.01 { return "speaker.slash.fill" }
        return volume.value < 0.34 ? "speaker.wave.1.fill" : volume.value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        VStack(spacing: 8) {
            Button {
                // closed: open the bar; open: toggle mute
                if expanded { muted.toggle() }
                withAnimation(.easeOut(duration: 0.2)) { keepOpen() }
            } label: {
                Image(systemName: symbol).font(.footnote).dynamicTypeSize(...DynamicTypeSize.xLarge).frame(width: 30, height: 30)
            }
            .accessibilityLabel(muted ? tr("Unmute", "소리 켜기") : tr("Mute", "소리 끄기"))
            if expanded { GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule().fill(.white.opacity(0.28))
                    Capsule().fill(.white.opacity(muted ? 0.45 : 0.95)).frame(height: max(geo.size.height * CGFloat(volume.value), 6))
                }
                .contentShape(Rectangle().inset(by: -14))
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    volume.set(Float(1 - min(max(drag.location.y / geo.size.height, 0), 1)))
                    if muted { muted = false }
                    keepOpen()
                })
            }
            .frame(width: 7, height: height)
            .accessibilityIdentifier("volumeBar")
            .transition(.opacity) }
        }
        // the hardware buttons open it too, so the level is seen while it changes
        .onChange(of: volume.value) { _, _ in withAnimation(.easeOut(duration: 0.2)) { keepOpen() } }
        .foregroundStyle(.white)
        .padding(.vertical, 8).padding(.horizontal, 7)
        .background(.black.opacity(0.35), in: Capsule())
    }
}
