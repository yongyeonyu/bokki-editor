import AVKit
import EditorAgent
import BOKKICore
import SwiftUI

struct RemovedScenes: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.project.cuts.filter(\.isDeleted)) { cut in
                        NavigationLink {
                            SceneReview(model: model, cut: cut, close: { dismiss() })
                        } label: {
                            HStack {
                                RemovedThumbnail(asset: model.videos[cut.clipID], start: cut.start.cmTime)
                                VStack(alignment: .leading) {
                                    Text(model.project.clip(cut.clipID)?.filename ?? "").lineLimit(1)
                                    Text(String(format: "%.2f – %.2f s", cut.start.seconds, cut.end.seconds))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier("reviewRemovedScene")
                    }
                } header: {
                    Text(tr("Watch without restoring. These scenes stay out of your saved video.",
                            "복원하지 않고 먼저 볼 수 있어요. 저장할 영상에는 나오지 않아요."))
                }
            }
            .navigationTitle(tr("Removed scenes", "지운 장면"))
            .toolbar { Button(tr("Close", "닫기")) { dismiss() } }
        }
        .preferredColorScheme(.dark)
    }
}

private struct SceneReview: View {
    let model: EditorModel
    let cut: Cut
    let close: () -> Void
    @State private var player = AVPlayer()
    @State private var boundaries: [CMTime] = []
    @State private var lower = 0
    @State private var upper = 0
    @State private var failed = false
    @State private var playing = false
    @State private var pausedAt: CMTime?
    @State private var request = ""
    @State private var asking = false
    @State private var requestError = false
    @AppStorage(RestorePolicy.local) private var allowsRangeRequests = true
    @State private var proposal: RestorePreview?
    @State private var previous = (0, 0)

    private var canTrim: Bool {
        !failed && cut.timelapse == nil && cut.speedGroup == nil && boundaries.count > 2
    }

    private func suggest() {
        guard allowsRangeRequests else { return }
        defer { request = "" }
        do {
            let preview = try RestorePreview(request: request, project: model.project, cut: cut, boundaries: boundaries)
            if proposal == nil { previous = (lower, upper) }
            proposal?.cancel()
            proposal = preview
            lower = preview.lower
            upper = preview.upper
            scrub(end: false)
        } catch { requestError = true }
    }

    private func discard() {
        proposal?.cancel()
        proposal = nil
        lower = previous.0
        upper = previous.1
        scrub(end: false)
    }

    private var range: CMTimeRange {
        guard upper > lower, upper < boundaries.count else {
            return CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime)
        }
        return CMTimeRange(start: boundaries[lower], end: boundaries[upper])
    }

    private var layerSummary: String {
        let counts = model.project.layersForRestoration(cut.id, in: range)
        var items = [String]()
        if counts.pictures > 0 { items.append(tr("Overlays \(counts.pictures)", "꾸미기·겹친 영상 \(counts.pictures)개")) }
        if counts.sounds > 0 { items.append(tr("Sounds \(counts.sounds)", "추가한 소리 \(counts.sounds)개")) }
        if counts.captions > 0 { items.append(tr("Captions \(counts.captions)", "자막 \(counts.captions)개")) }
        return items.joined(separator: " · ")
    }

    /// The upper bound is exclusive. Display the last selected frame, never the next scene.
    private func scrub(end: Bool) {
        player.pause()
        playing = false
        pausedAt = nil
        player.currentItem?.forwardPlaybackEndTime = cut.end.cmTime
        player.seek(to: boundaries[end ? upper - 1 : lower], toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func handle(_ end: Bool) -> some View {
        let name = end ? tr("End", "끝") : tr("Start", "시작")
        let value = Binding<Double>(get: { Double(end ? upper : lower) }, set: { new in
            if end { upper = min(boundaries.count - 1, max(lower + 1, Int(new.rounded()))) }
            else { lower = max(0, min(upper - 1, Int(new.rounded()))) }
            scrub(end: end)
        })
        return HStack {
            Text(name).font(.subheadline).frame(minWidth: 42, alignment: .leading)
            Slider(value: value, in: 0...Double(max(1, boundaries.count - 1)), step: 1)
                .accessibilityLabel(name)
                .accessibilityValue(String(format: "%.2f s", end ? range.end.seconds : range.start.seconds))
            Text(String(format: "%.2f", end ? range.end.seconds : range.start.seconds))
                .font(.caption.monospacedDigit()).frame(minWidth: 50, alignment: .trailing)
        }
    }

    @discardableResult private func restore(_ selection: CMTimeRange?) -> Bool {
        player.pause()
        guard model.project.cuts.contains(cut), model.perform({ project in
            if let proposal, let selection {
                try proposal.apply(to: &project, approvedCommand: proposal.proposal.command, selection: selection)
            } else {
                try project.restoreScene(cut.id, in: selection)
            }
        }) else { failed = true; return false }
        model.clearSelection()
        if let i = model.project.cuts.firstIndex(where: { $0.id == cut.id }) {
            model.time = model.project.timelineStart(ofCutAt: i)
            model.seekFull(model.time)
        }
        model.flash(tr("Scene restored", "장면을 복원했어요"))
        close()
        return true
    }

    var body: some View {
        VStack(spacing: 12) {
            if failed {
                Text(tr("Check the original and selected range.", "원본과 선택한 범위를 확인해 주세요."))
            } else {
                VideoPlayer(player: player).frame(minHeight: 120).allowsHitTesting(false)
            }
            Button {
                if playing {
                    player.pause()
                    pausedAt = player.currentTime()
                    playing = false
                } else {
                    player.currentItem?.forwardPlaybackEndTime = range.end
                    let start = pausedAt.flatMap { range.containsTime($0) ? $0 : nil } ?? range.start
                    player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
                    player.play()
                    playing = true
                }
            } label: {
                Label(playing ? tr("Pause", "일시 정지") : tr("Play selection", "이 구간만 재생"),
                      systemImage: playing ? "pause.fill" : "play.fill")
            }.disabled(failed || range.duration.seconds <= 0)
            .accessibilityIdentifier("playRemovedSelection")
            let details = layerSummary
            if !details.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("This plays the original. Restoring also brings back", "지금은 원본만 재생해요. 복원하면 함께 나와요."))
                        .foregroundStyle(.secondary)
                    Text(details).fontWeight(.semibold).accessibilityIdentifier("restoredLayers")
                }
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let proposal {
                Text(String(format: tr("Preview · %.2f–%.2f s", "미리보기 · %.2f~%.2f초"),
                            proposal.range.start.seconds, proposal.range.end.seconds))
                    .font(.headline.monospacedDigit()).accessibilityIdentifier("agentRestoreRange")
                RestoreAgentActions(preview: proposal, korean: AppLanguage.current == .ko,
                                    current: { self.proposal === proposal && proposal.matches(model.project, range) },
                                    apply: { restore(range) }, discard: discard)
                    .id(proposal.proposal.command)
                    .disabled(failed)
            } else if canTrim {
                HStack {
                    let seconds = range.duration.seconds / cut.speed
                    Text(String(format: tr("Restore %.2f s", "%.2f초 복원"), seconds))
                        .font(.headline.monospacedDigit()).accessibilityIdentifier("restoreLength")
                    Spacer()
                    Button(tr("Middle half", "가운데 절반")) {
                        let frames = boundaries.count - 1
                        lower = frames / 4
                        upper = max(lower + 1, frames * 3 / 4)
                        scrub(end: false)
                    }.accessibilityIdentifier("middleSelection")
                }
                handle(false)
                handle(true)
                Button(tr("Restore selection", "선택한 구간 복원")) { _ = restore(range) }
                    .buttonStyle(.borderedProminent)
                    .disabled(lower == 0 && upper == boundaries.count - 1)
                    .accessibilityIdentifier("restoreSelection")
            }
            if proposal == nil {
                Button(tr("Restore entire scene", "전체 복원")) { _ = restore(nil) }
                    .accessibilityIdentifier("restoreScene")
            }
        }
        .padding().navigationTitle(tr("Original scene", "지운 원본 장면")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if allowsRangeRequests && canTrim && proposal == nil {
                Button {
                    player.pause()
                    playing = false
                    request = ""
                    asking = true
                } label: {
                    Label(tr("Describe range", "범위 입력"), systemImage: "text.bubble")
                }.accessibilityIdentifier("agentRestoreRequest")
            }
        }
        .alert(tr("Which part?", "어느 구간을 복원할까요?"), isPresented: $asking) {
            TextField(tr("First 2 seconds", "앞 2초만 복원"), text: $request)
            Button(tr("Preview", "미리보기")) { suggest() }
            Button(tr("Cancel", "취소"), role: .cancel) { request = "" }
        } message: {
            Text(tr("Try “first 2 seconds”, “last 3 seconds” or “middle half”. Processed on this device.",
                    "‘앞 2초’, ‘마지막 3초’, ‘가운데 절반’처럼 입력하세요. 기기에서만 처리해요."))
        }
        .alert(tr("Check the range", "범위를 다시 확인해 주세요"), isPresented: $requestError) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: {
            Text(tr("Use “middle half” or a whole number of seconds shorter than this scene.",
                    "‘가운데 절반’ 또는 장면보다 짧은 범위를 ‘앞 1초’처럼 입력하세요."))
        }
        .onAppear {
            guard let asset = model.videos[cut.clipID] else { failed = true; return }
            if boundaries.isEmpty, let grid = model.grids[cut.clipID] {
                boundaries = [cut.start.cmTime] + grid.times.filter { $0 > cut.start.cmTime && $0 < cut.end.cmTime } + [cut.end.cmTime]
                upper = boundaries.count - 1
            }
            let item = AVPlayerItem(asset: asset)
            item.reversePlaybackEndTime = cut.start.cmTime
            item.forwardPlaybackEndTime = cut.end.cmTime
            player.replaceCurrentItem(with: item)
            player.seek(to: cut.start.cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { event in
            guard let item = event.object as? AVPlayerItem, item === player.currentItem else { return }
            playing = false
            pausedAt = nil
        }
        .onDisappear { proposal?.cancel(); proposal = nil; request = ""; player.pause(); playing = false; pausedAt = nil; player.replaceCurrentItem(with: nil) }
    }
}

private struct RemovedThumbnail: View {
    let asset: AVURLAsset?
    let start: CMTime
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).shadow(radius: 2)
        }
        .frame(width: 88, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: start.seconds) {
            image = nil
            guard let asset else { return }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let result = try? await generator.image(at: start)
            if !Task.isCancelled { image = result?.image }
        }
    }
}
