import BOKKICore
import AVFoundation
import SwiftUI

/// The preview on the whole screen (landscape allowed), playing the edit from the playhead. Tap the picture for the controls.
struct FullScreenPreview: View {
    let model: EditorModel
    var onClose: () -> Void
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            EditorPlayer(model: model).ignoresSafeArea()
            StillLayers(model: model).ignoresSafeArea()
            SubtitleOverlay(model: model).ignoresSafeArea().allowsHitTesting(false)
            Color.clear.contentShape(Rectangle()).onTapGesture { showControls() }
                .ignoresSafeArea()
                .accessibilityIdentifier("fullScreenSurface")
            if controlsVisible {
                VStack {
                    HStack {
                        Spacer()
                        Button(action: onClose) {
                            Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(.black.opacity(0.55), in: Circle())
                        }
                        .accessibilityLabel(tr("Close full screen", "전체 화면 닫기"))
                        .accessibilityIdentifier("closeFullScreen")
                    }
                    Spacer()
                    Button { model.togglePlay(); showControls() } label: {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 28)).foregroundStyle(.white)
                            .frame(width: 64, height: 64).background(.black.opacity(0.55), in: Circle())
                    }
                    .accessibilityLabel(model.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
                    Spacer()
                    VStack(spacing: 4) {
                        ProgressView(value: min(max(model.time.seconds, 0), max(model.duration.seconds, 0.001)), total: max(model.duration.seconds, 0.001))
                            .tint(.white)
                        HStack {
                            Text(formatDuration(model.time.seconds)); Spacer(); Text(formatDuration(model.duration.seconds))
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(.white)
                    }
                    .padding(10).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
                }
                .padding(16)
                .transition(.opacity)
            }
        }
        // VoiceOver: the two-finger scrub closes it, and the controls never hide while VoiceOver runs (a hidden close
        // button would leave no way out)
        .accessibilityAction(.escape) { onClose() }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            AppOrientationController.shared.allowLandscape()
            if !model.isPlaying { model.play() }
            showControls()
        }
        .onDisappear {
            hideTask?.cancel()
            AppOrientationController.shared.restorePortrait()
        }
    }

    /// Shows the controls; while the video plays they fade out after a moment.
    private func showControls() {
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible = true }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, model.isPlaying, !UIAccessibility.isVoiceOverRunning else { return }
            withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
        }
    }
}
