import AVKit
import EditorAgent
import BOKKICore
import SwiftUI

private func sceneTime(_ seconds: Double) -> String {
    let ticks = Int((seconds * 100).rounded())
    return String(format: "%02d:%02d.%02d", ticks / 6000, ticks / 100 % 60, ticks % 100)
}

struct RemovedScenes: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Cut]
    @State private var query = ""
    @State private var selecting = false
    @State private var selected = [UUID: Cut]()
    @State private var selectionFailed = false

    init(model: EditorModel, review: Cut? = nil) {
        self.model = model
        _path = State(initialValue: review.map { [$0] } ?? [])
    }

    private func restoreChecked(visible: Set<UUID>) {
        let ids = Set(selected.keys)
        let cuts = model.project.cuts.filter { ids.contains($0.id) }
        var first = 0
        guard !ids.isEmpty, ids.isSubset(of: visible), cuts.count == ids.count,
              cuts.allSatisfy({ selected[$0.id] == $0 && model.videos[$0.clipID] != nil }),
              model.perform({ first = try $0.restoreScenes(ids) }) else {
            selectionFailed = true
            return
        }
        model.clearSelection()
        model.time = model.project.timelineStart(ofCutAt: first)
        model.seekFull(model.time)
        model.flash(tr("Restored \(cuts.count) scenes", "장면 \(cuts.count)개를 복원했어요"))
        dismiss()
    }

    var body: some View {
        let removed = model.project.cuts.filter(\.isDeleted)
        let names = Dictionary(model.project.clips.map { ($0.id, $0.filename) }, uniquingKeysWith: { a, _ in a })
        let matches = removed.filter { cut in
            query.isEmpty || (names[cut.clipID] ?? "").localizedCaseInsensitiveContains(query)
                || sceneTime(cut.start.seconds).contains(query) || sceneTime(cut.end.seconds).contains(query)
        }
        let available = Set(matches.filter { model.videos[$0.clipID] != nil }.map(\.id))
        let length = removed.reduce(0.0) { $0 + $1.timelineDuration.seconds }
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(matches) { cut in
                        let name = names[cut.clipID] ?? tr("Original", "원본")
                        if selecting {
                            Button {
                                selected[cut.id] = selected[cut.id] == nil ? cut : nil
                            } label: {
                                HStack {
                                    Image(systemName: selected[cut.id] != nil ? "checkmark.circle.fill" : "circle")
                                        .font(.title2).foregroundStyle(Color.accentColor)
                                    row(cut, name)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected[cut.id] != nil ? .isSelected : [])
                            .disabled(!available.contains(cut.id))
                            .accessibilityIdentifier("checkRemovedScene")
                        } else {
                            NavigationLink(value: cut) { row(cut, name) }
                                .accessibilityIdentifier("reviewRemovedScene")
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("\(removed.count) removed · \(sceneTime(length))", "지운 장면 \(removed.count)개 · \(sceneTime(length))"))
                            .font(.headline.monospacedDigit()).foregroundStyle(.primary)
                        if selecting {
                            Text(tr("Select whole scenes to restore together. One Undo reverses the group.",
                                    "고른 장면은 전체 길이로 돌아와요. 한 번에 되돌릴 수 있어요."))
                            let all = available.isSubset(of: selected.keys)
                            Button(all ? tr("Deselect all", "모두 선택 해제") : tr("Select all listed", "목록 모두 선택")) {
                                selected.removeAll()
                                if !all {
                                    for cut in matches where available.contains(cut.id) { selected[cut.id] = cut }
                                }
                            }.disabled(available.isEmpty).frame(minHeight: 44)
                                .accessibilityIdentifier("selectVisibleScenes")
                        } else {
                            Text(tr("Tap to preview the original. Only restored parts return to your saved video.",
                                    "원본을 눌러 먼저 보세요. 복원한 부분만 저장할 영상에 다시 들어가요."))
                        }
                    }.textCase(nil)
                }
                if matches.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle(tr("Removed scenes", "지운 장면"))
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: query) { selected.removeAll() }
            .searchable(text: $query, prompt: tr("File name or time", "파일 이름 또는 원본 시간"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Close", "닫기")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? tr("Cancel", "취소") : tr("Select", "선택")) {
                        selected.removeAll()
                        selecting.toggle()
                    }.accessibilityIdentifier("selectRemovedScenes")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    Button { restoreChecked(visible: available) } label: {
                        Text(tr("Restore selected (\(selected.count))", "선택한 장면 \(selected.count)개 복원"))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }.buttonStyle(.borderedProminent).disabled(selected.isEmpty || !Set(selected.keys).isSubset(of: available))
                        .accessibilityIdentifier("restoreCheckedScenes").padding().background(.bar)
                }
            }
            .alert(tr("Recheck the originals and selection.", "원본과 선택한 장면을 다시 확인해 주세요."), isPresented: $selectionFailed) {
                Button(tr("OK", "확인"), role: .cancel) {}
            }
            .navigationDestination(for: Cut.self) { cut in
                SceneReview(model: model, cut: cut, close: { dismiss() })
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ cut: Cut, _ name: String) -> some View {
        HStack(spacing: 12) {
            RemovedThumbnail(asset: model.videos[cut.clipID], start: cut.start.cmTime, showsPlay: !selecting)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(sceneTime(cut.start.seconds)) – \(sceneTime(cut.end.seconds))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if model.videos[cut.clipID] == nil {
                    Label(tr("Original unavailable", "원본을 찾을 수 없어요"), systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .foregroundStyle(.primary).padding(.vertical, 3)
    }
}

private struct SceneReview: View {
    let model: EditorModel
    let cut: Cut
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var player = AVPlayer()
    @State private var boundaries: [CMTime] = []
    @State private var lower = 0
    @State private var upper = 0
    @State private var preparing = true
    @State private var failed = false
    @State private var canCompare = false
    @State private var comparing = false
    @State private var playing = false
    @State private var pausedAt: CMTime?
    @State private var details = ""
    @State private var computedFor: CMTimeRange?
    @State private var pendingSeek: Task<Void, Never>?
    @State private var seekTarget = CMTime.zero
    @State private var request = ""
    @State private var asking = false
    @State private var requestError = false
    @AppStorage(RestorePolicy.local) private var allowsRangeRequests = true
    @State private var proposal: RestorePreview?
    @State private var previous = (0, 0)

    private var canTrim: Bool {
        !failed && cut.timelapse == nil && cut.speedGroup == nil && cut.speedCurve == nil && boundaries.count > 2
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

    private func updateSummary(_ selection: CMTimeRange) async {
        let project = model.project
        let id = cut.id
        guard project.overlays != nil || project.audioClips != nil || project.subtitles != nil else { return }
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        let counts = await Task.detached(priority: .userInitiated) {
            project.layersForRestoration(id, in: selection)
        }.value
        guard !Task.isCancelled, selection == range else { return }
        var items = [String]()
        if counts.pictures > 0 { items.append(tr("Overlays \(counts.pictures)", "꾸미기·겹친 영상 \(counts.pictures)개")) }
        if counts.sounds > 0 { items.append(tr("Sounds \(counts.sounds)", "추가한 소리 \(counts.sounds)개")) }
        if counts.captions > 0 { items.append(tr("Captions \(counts.captions)", "자막 \(counts.captions)개")) }
        details = items.joined(separator: " · ")
        computedFor = selection
    }

    /// The upper bound is exclusive. Display the last selected frame, never the next scene.
    private func scrub(end: Bool, dragging: Bool = false) {
        player.pause()
        playing = false
        pausedAt = nil
        player.currentItem?.forwardPlaybackEndTime = cut.end.cmTime
        seekTarget = boundaries[end ? upper - 1 : lower]
        if dragging {
            // While dragging keep just the most recent request for each preview tick.
            guard pendingSeek == nil else { return }
            pendingSeek = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                pendingSeek = nil
                _ = await player.seek(to: seekTarget, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        } else {
            pendingSeek?.cancel()
            pendingSeek = nil
            player.seek(to: seekTarget, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func choose(_ start: Int, _ end: Int) {
        lower = start
        upper = max(start + 1, end)
        scrub(end: false)
    }

    private var presets: some View {
        let last = boundaries.count - 1
        let second = CMTime(value: 1, timescale: 1)
        let firstSecond = RestorePreview.edgeSelection(in: boundaries, length: second, fromEnd: false)?.upperBound ?? last
        let lastSecond = RestorePreview.edgeSelection(in: boundaries, length: second, fromEnd: true)?.lowerBound ?? 0
        return ViewThatFits(in: .horizontal) {
            HStack { choices(last, firstSecond, lastSecond) }.fixedSize()
            VStack { choices(last, firstSecond, lastSecond) }
        }.buttonStyle(.bordered).font(.subheadline)
    }

    @ViewBuilder private func choices(_ last: Int, _ front: Int, _ back: Int) -> some View {
        if front < last {
            Button(tr("First 1s", "앞 1초")) { choose(0, front) }.accessibilityIdentifier("firstSecond")
        }
        Button(tr("Middle half", "가운데 절반")) { choose(last / 4, last * 3 / 4) }
            .accessibilityIdentifier("middleSelection")
        if back > 0 {
            Button(tr("Last 1s", "끝 1초")) { choose(back, last) }.accessibilityIdentifier("lastSecond")
        }
    }

    private func nudge(_ end: Bool, _ delta: Int) -> some View {
        let index = (end ? upper : lower) + delta
        let valid = end ? index > lower && index < boundaries.count : index >= 0 && index < upper
        let edge = end ? tr("End", "끝") : tr("Start", "시작")
        return Button {
            if end { upper = index } else { lower = index }
            scrub(end: end)
        } label: {
            Image(systemName: delta > 0 ? "forward.frame.fill" : "backward.frame.fill")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(edge + (delta > 0 ? tr(" plus one frame", " 한 프레임 뒤로") : tr(" minus one frame", " 한 프레임 앞으로")))
        .accessibilityIdentifier((end ? "end" : "start") + (delta > 0 ? "NextFrame" : "PreviousFrame"))
        .disabled(!valid)
    }

    private func handle(_ end: Bool) -> some View {
        let name = end ? tr("End", "끝") : tr("Start", "시작")
        let value = Binding<Double>(get: { Double(end ? upper : lower) }, set: { new in
            if end { upper = min(boundaries.count - 1, max(lower + 1, Int(new.rounded()))) }
            else { lower = max(0, min(upper - 1, Int(new.rounded()))) }
            scrub(end: end, dragging: true)
        })
        let stamp = Text(sceneTime(end ? range.end.seconds : range.start.seconds))
            .font(.caption.monospacedDigit())
        let controls = HStack(spacing: 2) {
            nudge(end, -1)
            Slider(value: value, in: 0...Double(max(1, boundaries.count - 1)), step: 1) { editing in
                if !editing { scrub(end: end) }
            }
                .accessibilityLabel(name)
                .accessibilityValue(String(format: "%.2f s", end ? range.end.seconds : range.start.seconds))
            nudge(end, 1)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Text(name).font(.subheadline).frame(minWidth: 42, alignment: .leading)
                controls.frame(minWidth: 210)
                stamp.fixedSize()
            }
            VStack(spacing: 0) {
                LabeledContent(name) { stamp }.font(.subheadline)
                controls
            }
        }
    }

    @discardableResult private func restore(_ selection: CMTimeRange?) -> Bool {
        player.pause()
        guard model.videos[cut.clipID] != nil, model.project.cuts.contains(cut), model.perform({ project in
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

    private var selectionButton: some View {
        Button { _ = restore(range) } label: {
            Text(tr("Restore selection", "선택한 구간 복원")).frame(maxWidth: .infinity, minHeight: 38)
        }.accessibilityIdentifier("restoreSelection")
    }

    private var entireButton: some View {
        Button { _ = restore(nil) } label: {
            Text(tr("Restore entire scene", "전체 복원")).frame(maxWidth: .infinity, minHeight: 38)
        }.disabled(failed).accessibilityIdentifier("restoreScene")
    }

    var body: some View {
        let selection = range
        let partial = canTrim && (lower != 0 || upper != boundaries.count - 1)
        ScrollView {
          VStack(spacing: 10) {
            if failed {
                Text(tr("Check the original and selected range.", "원본과 선택한 범위를 확인해 주세요."))
            } else {
                VideoPlayer(player: player).aspectRatio(16/9, contentMode: .fit).frame(maxHeight: 290)
                    .background(.black).clipShape(RoundedRectangle(cornerRadius: 14)).allowsHitTesting(false)
            }
            let actions = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
            actions {
                Button {
                    if playing {
                        player.pause()
                        pausedAt = player.currentTime()
                        playing = false
                    } else {
                        pendingSeek?.cancel()
                        pendingSeek = nil
                        player.currentItem?.forwardPlaybackEndTime = range.end
                        let start = pausedAt.flatMap { range.containsTime($0) ? $0 : nil } ?? range.start
                        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
                        player.play()
                        playing = true
                    }
                } label: {
                    Label(playing ? tr("Pause", "일시 정지") : tr("Play selection", "이 구간만 재생"),
                          systemImage: playing ? "pause.fill" : "play.fill").frame(minHeight: 44)
                }.disabled(failed || range.duration.seconds <= 0)
                .accessibilityIdentifier("playRemovedSelection")
                if !failed && !preparing && canCompare {
                    Button {
                        pendingSeek?.cancel()
                        player.pause()
                        playing = false
                        comparing = true
                    } label: {
                        Label(tr("Compare before and after", "복원 전후 비교"), systemImage: "rectangle.split.2x1")
                            .frame(minHeight: 44)
                    }.accessibilityIdentifier("compareRestoration")
                }
            }.font(.subheadline)
            if computedFor == selection && !details.isEmpty {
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
                    Button(tr("Reset", "범위 초기화")) { choose(0, boundaries.count - 1) }
                        .disabled(!partial).accessibilityIdentifier("resetSelection")
                }
                GeometryReader { geo in
                    let scale = geo.size.width / (cut.end.seconds - cut.start.seconds)
                    Capsule().fill(.secondary.opacity(0.3))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor)
                                .frame(width: max(2, selection.duration.seconds * scale))
                                .offset(x: (selection.start.seconds - cut.start.seconds) * scale)
                        }
                }.frame(height: 7).accessibilityHidden(true)
                presets
                VStack(spacing: 0) {
                    handle(false)
                    handle(true)
                }
                Text(tr("Use the arrows to adjust by one frame. The rest stays in Removed scenes.",
                        "화살표로 한 프레임씩 조절하세요. 나머지는 지운 장면에 남아요."))
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            } else if preparing && !failed {
                ProgressView(tr("Finding frames…", "프레임을 찾고 있어요…"))
            } else if !failed {
                Text(tr("Only the whole scene can be restored here.", "이 장면은 전체만 복원할 수 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
          }.padding()
        }
        .task(id: selection) { await updateSummary(selection) }
        .safeAreaInset(edge: .bottom) {
            if proposal == nil && !preparing {
                VStack(spacing: 4) {
                    if partial {
                        selectionButton.buttonStyle(.borderedProminent)
                        entireButton
                    } else {
                        entireButton.buttonStyle(.borderedProminent)
                        if canTrim && !typeSize.isAccessibilitySize { selectionButton.disabled(true) }
                    }
                }.padding(.horizontal).padding(.top, 8).background(.bar)
            }
        }
        .navigationTitle(tr("Original scene", "지운 원본 장면")).navigationBarTitleDisplayMode(.inline)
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
        .sheet(isPresented: $comparing) {
            RestorationComparison(model: model, cut: cut, selection: selection)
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
            let item = AVPlayerItem(asset: asset)
            item.reversePlaybackEndTime = cut.start.cmTime
            item.forwardPlaybackEndTime = cut.end.cmTime
            player.replaceCurrentItem(with: item)
            player.seek(to: cut.start.cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        .task(id: cut.id) {
            defer { preparing = false }
            let context = model.project.restorationPreview(cut, selection: range, restored: false)
            canCompare = !context.isEmpty && context.allSatisfy { model.videos[$0.clipID] != nil }
            guard boundaries.isEmpty, cut.timelapse == nil, cut.speedGroup == nil, cut.speedCurve == nil,
                  let grid = model.grids[cut.clipID] else { return }
            let source = CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime)
            let edges = await Task.detached(priority: .userInitiated) {
                grid.restorationBoundaries(in: source)
            }.value
            guard !Task.isCancelled else { return }
            boundaries = edges
            upper = max(0, edges.count - 1)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { event in
            guard let item = event.object as? AVPlayerItem, item === player.currentItem else { return }
            failed = true
            playing = false
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { event in
            guard let item = event.object as? AVPlayerItem, item === player.currentItem else { return }
            playing = false
            pausedAt = nil
        }
        .onDisappear {
            pendingSeek?.cancel()
            pendingSeek = nil
            proposal?.cancel()
            proposal = nil
            request = ""
            player.pause()
            playing = false
            pausedAt = nil
            player.replaceCurrentItem(with: nil)
        }
    }
}

private struct RemovedThumbnail: View {
    let asset: AVURLAsset?
    let start: CMTime
    let showsPlay: Bool
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            if showsPlay {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).shadow(radius: 2)
            }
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


/// Play bounded, silent source segments without changing the project or the main player.
private struct RestorationComparison: View {
    let model: EditorModel
    let cut: Cut
    let selection: CMTimeRange
    @Environment(\.dismiss) private var dismiss
    @State private var restored = false
    @State private var queue = AVQueuePlayer()
    @State private var failed = false
    @State private var loading = true
    @State private var replay = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker(tr("Compare", "비교"), selection: $restored) {
                    Text(tr("Before", "복원 전")).tag(false)
                    Text(tr("After", "복원 후")).tag(true)
                }.pickerStyle(.segmented)
                if failed {
                    ContentUnavailableView(tr("Check the original clips", "앞뒤 원본을 확인해 주세요"),
                                           systemImage: "video.slash")
                } else if loading {
                    ProgressView().frame(maxHeight: .infinity)
                } else {
                    VideoPlayer(player: queue).allowsHitTesting(false)
                    Button { replay += 1 } label: {
                        Label(tr("Play again", "다시 재생"), systemImage: "arrow.counterclockwise")
                    }.accessibilityIdentifier("repeatComparison")
                }
                Text(tr("Up to one second on each side. Original footage without sound, effects or speed changes.",
                        "앞뒤 최대 1초씩 이어 봅니다. 소리와 효과 없이 원본 속도로 재생해요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding()
            .navigationTitle(tr("Compare", "복원 전후 비교")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(tr("Close", "닫기")) { dismiss() }.accessibilityIdentifier("closeComparison")
            }
        }
        .task(id: replay) { await play() }
        .onChange(of: restored) { replay += 1 }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { event in
            guard let item = event.object as? AVPlayerItem, queue.items().contains(where: { $0 === item }) else { return }
            queue.pause()
            failed = true
        }
        .onDisappear { queue.pause(); queue.removeAllItems() }
    }

    @MainActor private func play() async {
        queue.pause()
        queue.removeAllItems()
        failed = false
        loading = true
        let parts = model.project.restorationPreview(cut, selection: selection, restored: restored)
        do {
            guard !parts.isEmpty else { throw CocoaError(.fileReadUnknown) }
            var items: [AVPlayerItem] = []
            for part in parts {
                try Task.checkCancellation()
                guard let asset = model.videos[part.clipID],
                      let source = try await asset.loadTracks(withMediaType: .video).first else {
                    throw CocoaError(.fileReadUnknown)
                }
                let clip = AVMutableComposition()
                guard let track = clip.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw CocoaError(.fileReadUnknown) }
                try track.insertTimeRange(part.range, of: source, at: .zero)
                track.preferredTransform = try await source.load(.preferredTransform)
                items.append(AVPlayerItem(asset: clip))
            }
            try Task.checkCancellation()
            queue = AVQueuePlayer(items: items)
            loading = false
            queue.play()
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            failed = true
        }
    }
}
