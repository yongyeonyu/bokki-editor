import BOKKICore
import Photos
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @State var model: EditorModel
    let library: PhotoLibrary
    /// Set when this is a single album video: swiping past the video moves to the neighbouring album video
    /// (delta, current asset id) and returns false at either end of the album.
    var onAlbumStep: ((Int, String) -> Bool)?
    /// Projects and settings open from the More menu (the app starts in the editor, there is no home screen).
    var onProjects: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    /// The album the + opens (exclude, add, close). Without one the plain add-videos sheet is used.
    var picker: ((_ exclude: Set<String>, _ add: @escaping ([PHAsset]) -> Void, _ close: @escaping () -> Void) -> AnyView)? = nil
    let onClose: () -> Void

    @State private var confirmDiscard = false
    @State private var deviceVolume = DeviceVolume()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showAddClips = false
    @State private var showAdjust = false
    @State private var showGapSheet = false
    @State private var showAddOverlay = false
    @State private var showOverlaySheet = false
    @State private var showAddVideoSound = false
    @State private var showMusicPicker = false
    @State private var showAudioSheet = false
    @State private var dissolveSpot: EditorModel.DissolveSpot?
    @State private var confirmRevert = false
    @State private var viewportWidth: CGFloat = 0
    @State private var pageOffset: CGFloat = 0

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            switch model.loadState {
            case .loading:
                VStack(spacing: 20) {
                    ProgressView(tr("Loading video…", "영상을 불러오는 중…"))
                    Button(tr("Cancel", "취소"), action: onClose).buttonStyle(.bordered)
                }
            case .failed(let message):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(message).multilineTextAlignment(.center).padding(.horizontal, 32)
                    Button(tr("Close", "닫기"), action: onClose).buttonStyle(.borderedProminent)
                }
            case .ready:
                content
            }
        }
        .task {
            await model.load()
            let args = CommandLine.arguments
            if args.contains("-demo") { await model.runDemo() }
            if args.contains("-speed2") { model.applyDemoAdjustments() }
            if args.contains("-playtest") { await model.runPlayTest() }
            if args.contains("-touchtest") { await model.runTouchTest() }
            if args.contains("-export") { await model.export() }
            if args.contains("-save") { _ = model.save() }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.autosaveNow() } }
        .confirmationDialog(tr("Revert to the original cuts?", "원본 상태로 되돌릴까요?"), isPresented: $confirmRevert, titleVisibility: .visible) {
            Button(tr("Revert", "되돌리기"), role: .destructive) { model.revertToOriginal() }
            Button(tr("Keep edits", "편집 유지"), role: .cancel) {}
        } message: { Text(tr("Every video goes back to its full length. Undo brings the edits back.", "모든 영상이 원래 길이로 돌아갑니다. 되돌리기로 편집을 다시 불러올 수 있습니다.")) }
        .confirmationDialog(tr("Discard changes?", "변경 사항을 버릴까요?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(tr("Discard Changes", "변경 사항 버리기"), role: .destructive, action: onClose)
            Button(tr("Keep Editing", "계속 편집"), role: .cancel) {}
        }
        .alert(tr("Couldn't add videos", "영상을 추가하지 못했습니다"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .sheet(isPresented: $showAddClips) {
            let exclude = Set(model.project.clips.map(\.assetIdentifier))
            let add: ([PHAsset]) -> Void = { assets in Task { await model.insertClips(assets, atPlayhead: true) } }
            if let picker {
                picker(exclude, add, { showAddClips = false })
            } else {
                AddClipsSheet(library: library, exclude: exclude, onAdd: add)
            }
        }
        .sheet(item: Binding(get: { model.paywall }, set: { model.paywall = $0 })) { PaywallSheet(feature: $0) }
        .sheet(item: $dissolveSpot) { spot in
            DissolveSheet(current: spot.active) { seconds in model.setDissolve(seconds, afterCutID: spot.cutID) }
                .presentationDetents([.height(260)])
        }
        .sheet(isPresented: $showAddOverlay) {
            let add: ([PHAsset]) -> Void = { assets in Task { await model.addOverlays(assets) } }
            if let picker {
                picker([], add, { showAddOverlay = false })
            } else {
                AddClipsSheet(library: library, exclude: [], onAdd: add)
            }
        }
        .sheet(isPresented: $showAddVideoSound) {
            let add: ([PHAsset]) -> Void = { assets in Task { await model.addVideoSounds(assets) } }
            if let picker {
                picker([], add, { showAddVideoSound = false })
            } else {
                AddClipsSheet(library: library, exclude: [], onAdd: add)
            }
        }
        .fileImporter(isPresented: $showMusicPicker, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { Task { await model.addMusic(from: url) } }
        }
        .sheet(isPresented: $showAudioSheet) {
            if let clip = model.selectedAudio {
                AudioSheet(clip: clip) { volume, fadeIn, fadeOut in model.applyAudioLook(volume: volume, fadeIn: fadeIn, fadeOut: fadeOut) }
                    .presentationDetents([.height(330)])
            }
        }
        .sheet(isPresented: $showOverlaySheet) {
            if let overlay = model.selectedOverlay {
                OverlaySheet(overlay: overlay) { style, muted, volume in model.applyOverlaySettings(style, muted: muted, volume: volume) }
                    .presentationDetents([.height(430)])
            }
        }
        .sheet(isPresented: $showGapSheet) {
            GapSheet { seconds in model.addGap(seconds: seconds) }
                .presentationDetents([.height(250)])
        }
        .sheet(isPresented: $showAdjust) {
            if let cut = model.targetCut { AdjustSheet(cut: cut) { speed, volume, muted, fadeIn, fadeOut in model.adjustTarget(speed: speed, volume: volume, muted: muted, fadeIn: fadeIn, fadeOut: fadeOut) } }
        }
        .sheet(isPresented: $model.showOutputOptions) {
            OutputSheet(model: model) { model.showOutputOptions = false; Task { await model.requestExport() } }
        }
        .sheet(isPresented: Binding(get: { model.exportStage != .idle }, set: { if !$0 { model.cancelExport() } })) {
            ExportSheet(model: model).interactiveDismissDisabled(model.isExporting)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            preview
            ClipStrip(model: model, onAdd: { showAddClips = true })
            readout
            timelineRow
            toolbar
        }
        .padding(.bottom, 6)
    }


    // MARK: - Pieces

    private var topBar: some View {
        let empty = model.project.clips.isEmpty
        return VStack(spacing: 10) {
            HStack {
                // every edit is saved by itself: the bar shows the project's name and that it is kept
                VStack(alignment: .leading, spacing: 1) {
                    Text(RootView.displayName(of: model.project)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if !empty { Label(tr("Saved automatically", "자동 저장됨"), systemImage: "checkmark.icloud").font(.caption2).foregroundStyle(.secondary) }
                }
                Spacer()
                // Export is on the bar, not in the menu: it is what the edit is for
                pill(tr("Export", "내보내기"), tint: true) { Task { await model.openOutputOptions() } }
                    .opacity(model.project.hasKeptCuts ? 1 : 0.35).disabled(!model.project.hasKeptCuts)
                    .accessibilityIdentifier("exportVideo")
            }
            HStack(alignment: .center, spacing: 10) {
                infoLine
                Menu {
                    Button { showAddClips = true } label: { Label(tr("Add videos", "영상 추가"), systemImage: "plus.rectangle.on.rectangle") }
                    Button { Task { await model.saveCurrentFrame() } } label: { Label(tr("Save frame as photo", "현재 프레임을 사진으로 저장"), systemImage: "camera.viewfinder") }
                    if !empty { Button { model.autosaveNow(); onClose() } label: { Label(tr("Start a new edit", "새 편집 시작"), systemImage: "square.and.pencil") } }
                    if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                    if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                    Button(role: .destructive) { confirmRevert = true } label: { Label(tr("Revert to original", "원본으로 되돌리기"), systemImage: "arrow.counterclockwise") }
                        .disabled(model.project.cuts.count == model.project.clips.count && !model.project.cuts.contains { $0.isDeleted || $0.needsRender || $0.transitionOut != nil })
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .glassCircle()
                .accessibilityLabel(tr("More", "더 보기"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// The name, size, frame rate, sound and bit rate of the video under the playhead.
    private var infoLine: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let info = model.currentInfo {
                Text(info.name).font(.caption.weight(.semibold)).lineLimit(1)
                Text("\(info.size) · \(info.frameRate) · \(info.audio) · \(info.bitRate)").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Text(tr("Add a video to start", "영상을 추가해 시작하세요")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("videoInfo")
    }

    /// The preview pages by swipe: between the videos of a project, or through the album for a single video.
    private var pagesBySwipe: Bool { model.clipOrder.count > 1 || onAlbumStep != nil }

    @State private var showFullScreen = false

    private var preview: some View {
        ZStack {
            if model.project.clips.isEmpty {
                // nothing added yet: the + adds videos (the app starts here)
                Color(.secondarySystemBackground)
                Button { showAddClips = true } label: {
                    VStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 48, weight: .light))
                        Text(tr("Add videos", "영상 추가")).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 170, height: 170)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 26))
                }
                .accessibilityIdentifier("addFirstVideos")
            } else {
                PlayerView(player: model.player)
                OverlayHandles(model: model)
            }
            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast).font(.footnote).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 10)
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !model.project.clips.isEmpty {
                Button { showFullScreen = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 32, height: 32).background(.black.opacity(0.5), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .padding(4)
                .accessibilityLabel(tr("Full screen", "전체 화면"))
                .accessibilityIdentifier("fullScreenButton")
            }
        }
        .overlay(alignment: .trailing) {
            if !model.project.clips.isEmpty { VolumeBar(volume: deviceVolume, muted: $model.isMuted).padding(.trailing, 8) }
        }
        .background(HiddenVolumeView(volume: deviceVolume).frame(width: 1, height: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .offset(x: pageOffset)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        // Album-style paging: swipe the preview left/right to move to the next/previous video; the timeline follows.
        .gesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    guard pagesBySwipe, abs(value.translation.width) > abs(value.translation.height) else { return }
                    pageOffset = value.translation.width / 3
                }
                .onEnded { value in
                    let dx = value.translation.width
                    guard pagesBySwipe, abs(dx) > 50, abs(dx) > abs(value.translation.height) * 1.5 else {
                        withAnimation(.spring(duration: 0.25)) { pageOffset = 0 }
                        return
                    }
                    let direction = dx < 0 ? 1 : -1
                    if model.clipOrder.count <= 1, let step = onAlbumStep, let assetID = model.project.clips.first?.assetIdentifier {
                        // Single album video: keep the edit points (JSON) before moving on; stops at the ends of the album.
                        if model.hasEdits, !model.save() {                 // never move on and lose the edits
                            withAnimation(.spring(duration: 0.25)) { pageOffset = 0 }
                        } else if step(direction, assetID) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        else { withAnimation(.spring(duration: 0.25)) { pageOffset = 0 } }
                    } else if model.stepClip(direction) {
                        // the new page slides in from the side the finger moved towards
                        pageOffset = CGFloat(direction) * 120
                        withAnimation(.spring(duration: 0.35)) { pageOffset = 0 }
                    } else {
                        withAnimation(.spring(duration: 0.25)) { pageOffset = 0 }
                    }
                }
        )
        .accessibilityAction(named: tr("Next video", "다음 영상")) { model.stepClip(1) }
        .accessibilityAction(named: tr("Previous video", "이전 영상")) { model.stepClip(-1) }
        .accessibilityIdentifier("preview")
        .fullScreenCover(isPresented: $showFullScreen) { FullScreenPreview(model: model) { showFullScreen = false } }
    }

    private var readout: some View {
        VStack(spacing: 0) {
        HStack(spacing: 14) {
            // one frame back / forward, right next to the time they move
            HStack(spacing: 2) {
                Button { model.stepFrame(-1) } label: { Image(systemName: "chevron.left").font(.caption.weight(.bold)).frame(width: 28, height: 24) }
                    .accessibilityLabel(tr("Previous frame", "이전 프레임")).accessibilityIdentifier("frameBack")
                Text(formatTime(model.time)).font(.system(.callout, design: .monospaced)).fontWeight(.medium).lineLimit(1).fixedSize()
                Button { model.stepFrame(1) } label: { Image(systemName: "chevron.right").font(.caption.weight(.bold)).frame(width: 28, height: 24) }
                    .accessibilityLabel(tr("Next frame", "다음 프레임")).accessibilityIdentifier("frameForward")
            }
            .tint(.primary)
            Text(tr("Total \(formatTime(model.duration))", "전체 \(formatTime(model.duration))")).foregroundStyle(.secondary)
            Text(tr("Kept \(formatTime(model.project.keptDuration))", "남김 \(formatTime(model.project.keptDuration))")).foregroundStyle(.secondary)
            if let cut = model.targetCut, cut.isDeleted { Text(tr("Deleted", "삭제됨")).foregroundStyle(.red) }
        }
        .font(.system(.caption, design: .monospaced))
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.bottom, 2)
        // what the export will do: green = exact copy, orange = re-encoded (the lines under the cuts show where)
        if let summary = model.losslessSummary {
            HStack(spacing: 10) {
                Label(tr("Exact copy \(formatTime(CMTime(seconds: summary.copied, preferredTimescale: 600)))", "무손실 \(formatTime(CMTime(seconds: summary.copied, preferredTimescale: 600)))"), systemImage: "circle.fill")
                    .foregroundStyle(Color(red: 0.0, green: 0.74, blue: 0.3))
                if summary.reencoded > 0.05 {
                    Label(tr("Re-encoded \(formatTime(CMTime(seconds: summary.reencoded, preferredTimescale: 600)))", "재인코딩 \(formatTime(CMTime(seconds: summary.reencoded, preferredTimescale: 600)))"), systemImage: "circle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .labelStyle(SmallDotLabelStyle())
            .font(.system(.caption2, design: .monospaced))
            .padding(.bottom, 4)
            .accessibilityIdentifier("losslessSummary")
        }
        }
    }

    private var timelineRow: some View {
        HStack(spacing: 6) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3).frame(width: 40, height: TimelineView.stripHeight)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            }
            .tint(.primary)
            .accessibilityLabel(model.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
            TimelineView(model: model, onDissolve: { dissolveSpot = $0 })
                .overlay(alignment: .topLeading) { uiTestProbe }
        }
        .padding(.horizontal, 12)
        .background(GeometryReader { geo in Color.clear.onAppear { fitOnce(geo.size.width) } })
    }

    /// Exposes exact numbers to XCUITest (only with `-ui-test`); invisible and ignored otherwise.
    @ViewBuilder private var uiTestProbe: some View {
        if CommandLine.arguments.contains("-ui-test") {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("cutlist")
                .accessibilityLabel(model.uiTestState)
        }
    }

    private func fitOnce(_ width: CGFloat) {
        guard viewportWidth == 0 else { return }
        viewportWidth = width
        model.fit(width: width - 40 - 6 - 24)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            tool("scissors", tr("Split", "분할"), disabled: false) { model.split() }
            if model.selectedAudioID != nil {
                tool("trash", tr("Delete sound", "소리 삭제"), disabled: false) { model.removeSelectedAudio() }
            } else if model.selectedOverlayID != nil {
                tool("trash", tr("Delete overlay", "오버레이 삭제"), disabled: false) { model.removeSelectedOverlay() }
            } else if model.selectedGapCutID != nil {
                tool("trash", tr("Delete gap", "빈 구간 삭제"), disabled: false) { model.removeSelectedGap() }
            } else {
                tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                     model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil) { model.toggleDeleteOfTarget() }
            }
            Menu {
                Button { showGapSheet = true } label: { Label(tr("Add empty space…", "빈 구간 추가…"), systemImage: "rectangle.dashed") }
                Button { showAddOverlay = true } label: { Label(tr("Add overlay video…", "오버레이 영상 추가…"), systemImage: "rectangle.on.rectangle") }
                Button { model.moveTargetCutToOverlay() } label: { Label(tr("Move selected cut to overlay", "선택한 컷을 오버레이로"), systemImage: "arrow.up.square") }
                    .disabled(model.targetCut == nil || model.project.cuts.filter { !$0.isDeleted }.count < 2)
                Divider()
                Button { showMusicPicker = true } label: { Label(tr("Add music from Files…", "파일 앱에서 음악 추가…"), systemImage: "music.note") }
                Button { showAddVideoSound = true } label: { Label(tr("Add sound of an album video…", "앨범 영상의 소리 추가…"), systemImage: "waveform") }
                Button { model.detachTargetCutSound() } label: { Label(tr("Detach sound of selected cut", "선택한 컷의 소리 분리"), systemImage: "speaker.wave.2.circle") }
                    .disabled(model.targetCut == nil || model.targetCut?.isMuted == true)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "plus.rectangle.on.rectangle").font(.system(size: 18))
                    Text(tr("Insert", "삽입")).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
            .tint(.primary)
            .disabled(model.project.cuts.isEmpty)
            .opacity(model.project.cuts.isEmpty ? 0.35 : 1)
            .accessibilityIdentifier("insertMenu")
            // Speed, volume and mute live in their own sheet, opened only when needed.
            if model.selectedAudioID != nil {
                tool("slider.horizontal.3", tr("Sound", "소리"), disabled: false) { showAudioSheet = true }
            } else if model.selectedOverlayID != nil {
                tool("slider.horizontal.3", tr("Overlay", "오버레이"), disabled: false) { showOverlaySheet = true }
            } else {
                tool("slider.horizontal.3", tr("Clip", "클립 속성"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true) { showAdjust = true }
            }
            tool("arrow.uturn.backward", tr("Undo", "되돌리기"), disabled: !model.canUndo) { model.undo() }
            tool("arrow.uturn.forward", tr("Redo", "다시 실행"), disabled: !model.canRedo) { model.redo() }
        }
        // Frame stepping (VoiceOver adjusts the timeline by one frame) and fit-to-width have no buttons any more.
        .accessibilityAction(named: tr("Fit timeline", "타임라인 맞춤")) { model.fit(width: max(viewportWidth - 70, 100)) }
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func tool(_ symbol: String, _ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 18))
                Text(title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .tint(.primary)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
    }

    private func pill(_ title: String, tint: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).padding(.horizontal, 18).padding(.vertical, 9)
                .foregroundStyle(tint ? Color.accentColor : Color.primary)
                .background(.regularMaterial, in: Capsule())
        }
    }
}

private extension View {
    func glassCircle() -> some View {
        self.tint(.primary).background(.regularMaterial, in: Circle())
    }
}

// MARK: - Adjust (speed, volume)

struct AdjustSheet: View {
    let cut: Cut
    let apply: (Double, Double, Bool, Double, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var fadeIn: Double
    @State private var fadeOut: Double
    @State private var speed: Double
    @State private var volume: Double
    @State private var muted: Bool

    private static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16]

    init(cut: Cut, apply: @escaping (Double, Double, Bool, Double, Double) -> Void) {
        self.cut = cut
        self.apply = apply
        _fadeIn = State(initialValue: cut.fadeIn)
        _fadeOut = State(initialValue: cut.fadeOut)
        _speed = State(initialValue: cut.speed)
        _volume = State(initialValue: cut.volume)
        _muted = State(initialValue: cut.isMuted)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Speed", "속도")) {
                    Picker(tr("Speed", "속도"), selection: $speed) {
                        ForEach(Self.speeds, id: \.self) { Text(label($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("speedPicker")
                }
                Section(tr("Volume", "볼륨")) {
                    Toggle(tr("Mute this cut", "이 컷 음소거"), isOn: $muted)
                    Slider(value: $volume, in: Cut.volumeRange, step: 0.05)
                        .disabled(muted)
                    Text(muted ? tr("Muted", "음소거") : "\(Int((volume * 100).rounded()))%")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(tr("Sound fade", "소리 페이드")) {
                    Slider(value: $fadeIn, in: Cut.fadeRange, step: 0.1).disabled(muted)
                    Text(tr("Fade in: ", "페이드 인: ") + String(format: "%.1f s", fadeIn)).font(.footnote).foregroundStyle(.secondary)
                    Slider(value: $fadeOut, in: Cut.fadeRange, step: 0.1).disabled(muted)
                    Text(tr("Fade out: ", "페이드 아웃: ") + String(format: "%.1f s", fadeOut)).font(.footnote).foregroundStyle(.secondary)
                }
                if speed != 1 || muted || volume != 1 || fadeIn > 0 || fadeOut > 0 {
                    Section {
                        Label(speed != 1
                              ? tr("This cut will be re-encoded at the original quality settings. The rest stays an exact copy.", "이 컷은 원본과 같은 화질 설정으로 재인코딩되고, 나머지는 그대로 복사됩니다.")
                              : tr("Only this cut's sound will be re-encoded. The picture stays an exact copy.", "이 컷의 소리만 재인코딩되고 영상은 그대로 복사됩니다."),
                              systemImage: "info.circle")
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(tr("Clip properties", "클립 속성"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Apply", "적용")) { apply(speed, volume, muted, fadeIn, fadeOut); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func label(_ s: Double) -> String { s == s.rounded() ? "\(Int(s))×" : String(format: "%g×", s) }
}

// MARK: - Dissolve

/// Length of the cross-dissolve at one cut boundary, 0.1 to 1.0 s. Only that stretch is re-encoded.
struct DissolveSheet: View {
    let current: Double?
    let apply: (Double?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var seconds: Double

    init(current: Double?, apply: @escaping (Double?) -> Void) {
        self.current = current
        self.apply = apply
        _seconds = State(initialValue: current ?? 0.5)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text(String(format: tr("%.1f s", "%.1f초"), seconds)).font(.system(.title, design: .rounded)).fontWeight(.semibold).monospacedDigit()
                Slider(value: $seconds, in: Cut.transitionRange, step: 0.1) { Text(tr("Dissolve", "디졸브")) }
                    .accessibilityIdentifier("dissolveLength")
                Text(tr("The two cuts blend into each other for this long; only this stretch is re-encoded.", "두 컷이 이 시간 동안 서로 겹치며 바뀝니다. 이 구간만 재인코딩됩니다."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if current != nil {
                    Button(tr("Remove dissolve", "디졸브 없애기"), role: .destructive) { apply(nil); dismiss() }
                }
            }
            .padding(24)
            .navigationTitle(tr("Dissolve", "디졸브"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Apply", "적용")) { apply(seconds); dismiss() }.fontWeight(.semibold).accessibilityIdentifier("applyDissolve")
                }
            }
        }
    }
}

// MARK: - Export progress

// MARK: - Output (canvas, size)

/// Shown by the Export button: the shape of the frame and the size/quality of the file. "Original" keeps the lossless-first export.
struct OutputSheet: View {
    @Bindable var model: EditorModel
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Frame shape", "화면 비율")) {
                    Picker(tr("Frame shape", "화면 비율"), selection: $model.outputCanvas) {
                        Text(tr("Original", "원본")).tag(OutputSpec.Canvas.original)
                        Text("9:16").tag(OutputSpec.Canvas.portrait)
                        Text("1:1").tag(OutputSpec.Canvas.square)
                        Text("16:9").tag(OutputSpec.Canvas.landscape)
                    }
                    .pickerStyle(.segmented)
                    if model.outputCanvas != .original {
                        Picker(tr("Picture", "화면 채우기"), selection: $model.outputFit) {
                            Text(tr("Fit (black bars)", "맞춤 (검은 여백)")).tag(OutputSpec.Fit.fit)
                            Text(tr("Fill (crop)", "채우기 (잘라냄)")).tag(OutputSpec.Fit.fill)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section(tr("Size and quality", "크기·화질")) {
                    Picker(tr("Size and quality", "크기·화질"), selection: $model.outputPreset) {
                        Text(tr("Original", "원본 그대로")).tag(OutputSpec.Preset.original)
                        Text("1080p").tag(OutputSpec.Preset.hd1080)
                        Text("720p").tag(OutputSpec.Preset.hd720)
                        Text(tr("Small file", "작은 용량")).tag(OutputSpec.Preset.small)
                    }
                    .pickerStyle(.segmented)
                }
                if let out = model.outputSummary {
                    Section(tr("Output file", "내보낼 파일")) {
                        LabeledContent(tr("Resolution", "해상도"), value: out.resolution)
                        LabeledContent(tr("Frame rate", "프레임"), value: out.frameRate)
                        LabeledContent(tr("Quality", "화질"), value: out.quality)
                        LabeledContent(tr("Bit rate", "비트레이트"), value: out.bitRate)
                        LabeledContent(tr("Audio", "오디오"), value: out.audio)
                    }
                    .font(.subheadline)
                }
                Section {
                    if let spec = model.outputSpec {
                        Label(tr("\(spec.width)×\(spec.height) · every cut is re-encoded and verified", "\(spec.width)×\(spec.height) · 모든 컷을 재인코딩하고 검증합니다"), systemImage: "arrow.triangle.2.circlepath")
                        Text(tr("About ", "예상 용량 약 ") + ByteCountFormatter.string(fromByteCount: model.outputEstimateBytes, countStyle: .file))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Label(tr("Unchanged picture is copied exactly; only what must change is re-encoded.", "바뀌지 않는 영상은 그대로 복사하고, 바꿔야 하는 부분만 재인코딩합니다."), systemImage: "checkmark.seal")
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(tr("Export", "내보내기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Export", "내보내기"), action: start).fontWeight(.semibold).accessibilityIdentifier("startExport") }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ExportSheet: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 18) {
            switch model.exportStage {
            case .idle:
                EmptyView()
            case .exporting(let p):
                step(model.exportPreview?.isFullyLossless == false
                     ? tr("Exporting (copy + re-encode where needed)", "내보내는 중 (복사 + 필요한 부분만 재인코딩)")
                     : tr("Exporting without re-encoding", "재인코딩 없이 내보내는 중"), progress: p)
                if let preview = model.exportPreview, !preview.isFullyLossless { report(preview) }
                estimateLine(progress: p)
                cancelButton
            case .verifying(let p):
                step(tr("Verifying every frame and sample against the original", "원본과 한 프레임·한 샘플까지 같은지 검증하는 중"), progress: p)
                Text(tr("Keep BOKKI open until it is saved.", "저장이 끝날 때까지 앱을 열어 두세요.")).font(.footnote).foregroundStyle(.secondary)
                cancelButton
            case .saving:
                step(tr("Saving to your library", "앨범에 저장하는 중"), progress: nil)
            case .done(let notes):
                Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(.green)
                Text(tr("Saved to your library", "앨범에 저장했습니다")).font(.title3).fontWeight(.semibold)
                if let preview = model.exportPreview { report(preview) }
                ScrollView { VStack(spacing: 6) { ForEach(notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) } } }
                    .frame(maxHeight: 110)
                Button(tr("OK", "확인")) { model.exportStage = .idle }.buttonStyle(.borderedProminent)
            case .failed(let message):
                Image(systemName: "xmark.octagon.fill").font(.system(size: 48)).foregroundStyle(.red)
                Text(tr("Export failed", "내보내지 못했습니다")).font(.title3).fontWeight(.semibold)
                ScrollView { Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }.frame(maxHeight: 130)
                if model.canFallBack {
                    // TODO(M7): Pro feature — free users see the paywall here instead.
                    Text(tr("A re-encode at the original quality settings can be tried instead. It is verified the same way, but it is not a lossless copy.", "원본과 같은 화질 설정의 재인코딩으로 다시 시도할 수 있습니다. 같은 방식으로 검증하지만 무손실 복사는 아닙니다."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(tr("Re-encode instead", "재인코딩으로 다시 시도")) { model.startExport(fallback: true) }.buttonStyle(.borderedProminent)
                }
                Button(tr("Close", "닫기")) { model.exportStage = .idle }.buttonStyle(.bordered)
            }
        }
        .padding(28)
        .presentationDetents([.height(380)])
    }

    /// "About 85 MB · about 2 min left" (the time is the elapsed time scaled by the progress, shown once there is enough to go on).
    private func estimateLine(progress p: Double) -> some View {
        var parts: [String] = []
        if model.estimatedExportBytes > 0 {
            parts.append(tr("About ", "예상 용량 약 ") + ByteCountFormatter.string(fromByteCount: model.estimatedExportBytes, countStyle: .file))
        }
        if let start = model.exportStartedAt, p > 0.03, p < 1 {
            let remaining = Date().timeIntervalSince(start) * (1 - p) / p
            parts.append(remaining < 60 ? tr("about \(Int(remaining.rounded(.up))) s left", "약 \(Int(remaining.rounded(.up)))초 남음")
                                         : tr("about \(Int((remaining / 60).rounded(.up))) min left", "약 \(Int((remaining / 60).rounded(.up)))분 남음"))
        }
        return Text(parts.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
    }

    private var cancelButton: some View {
        Button(tr("Cancel export", "내보내기 취소")) { model.cancelExport() }.buttonStyle(.bordered)
    }

    /// "12.3 s exact copy, 1.0 s re-encoded"
    private func report(_ preview: ExportPreview) -> some View {
        let video = preview.reencodedVideoSeconds, audio = preview.reencodedAudioSeconds
        let text: String
        if preview.isFullyLossless {
            text = tr("Verified lossless. Your original is untouched.", "검증을 통과한 무손실 영상입니다. 원본은 그대로 남아 있어요.")
        } else {
            text = tr(String(format: "Exact copy: %.1f s · Re-encoded picture: %.1f s · Re-encoded sound: %.1f s (%.0f%% of the video). Verified; the original is untouched.", preview.copiedSeconds, video, audio, preview.reencodedFraction * 100),
                      String(format: "그대로 복사 %.1f초 · 재인코딩 영상 %.1f초 · 재인코딩 소리 %.1f초 (전체의 %.0f%%). 검증을 통과했고 원본은 그대로입니다.", preview.copiedSeconds, video, audio, preview.reencodedFraction * 100))
        }
        return Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func describe(_ item: ExportPreview.Item) -> String {
        let s = String(format: "%.1f", item.seconds)
        switch item.reason {
        case .privacyCut: return tr("\(s) s at a cut start re-encoded so deleted footage isn't left in the file", "컷 시작 \(s)초를 재인코딩해 지운 장면이 파일에 남지 않게 합니다")
        case .speed: return tr("\(s) s re-encoded for the speed change", "속도 변경으로 \(s)초를 재인코딩합니다")
        case .volume: return tr("\(s) s: sound re-encoded for the volume change (picture is copied)", "볼륨 변경으로 \(s)초의 소리를 재인코딩합니다 (영상은 복사)")
        case .fallback: return tr("\(s) s re-encoded (fallback)", "\(s)초를 재인코딩합니다 (대체 경로)")
        case .join: return tr("\(s) s of a video in another format is re-encoded to match the rest", "형식이 다른 영상 \(s)초를 나머지에 맞춰 재인코딩합니다")
        case .dissolve: return tr("\(s) s of dissolves re-encoded (the cuts around them are copied)", "디졸브 \(s)초를 재인코딩합니다 (주변 컷은 복사)")
        case .gap: return tr("\(s) s of empty timeline rendered as black and silence", "빈 구간 \(s)초를 검은 화면과 무음으로 만듭니다")
        }
    }

    private func step(_ title: String, progress: Double?) -> some View {
        VStack(spacing: 14) {
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let progress { ProgressView(value: progress).padding(.horizontal, 20); Text("\(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary) }
            else { ProgressView() }
        }
    }
}

/// A label with a small dot instead of a full-size icon.
private struct SmallDotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.system(size: 6)); configuration.title }
    }
}


/// How long an empty stretch to add at the playhead.
struct GapSheet: View {
    let add: (Double) -> Void
    @State private var seconds = 1.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Text(tr("Add empty space", "빈 구간 추가")).font(.headline)
            Text(tr("Black picture and silence, at the playhead. Everything after it moves later.", "재생헤드 위치에 검은 화면과 무음 구간을 넣습니다. 뒤의 컷은 그만큼 뒤로 밀립니다."))
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Slider(value: $seconds, in: 0.1...10, step: 0.1)
                Text(String(format: "%.1f s", seconds)).font(.body.monospacedDigit()).frame(width: 60, alignment: .trailing)
            }
            .padding(.horizontal)
            HStack(spacing: 10) {
                ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { preset in
                    Button(String(format: "%g s", preset)) { seconds = preset }.buttonStyle(.bordered)
                }
            }
            Button(tr("Add", "추가")) { add(seconds); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("addGap")
        }
        .padding(24)
    }
}


/// Opacity, size, position and sound of the selected overlay.
struct OverlaySheet: View {
    let overlay: OverlayClip
    let apply: (OverlayStyle, Bool, Double) -> Void
    @State private var style: OverlayStyle
    @State private var soundOn: Bool
    @State private var volume: Double
    @Environment(\.dismiss) private var dismiss

    init(overlay: OverlayClip, apply: @escaping (OverlayStyle, Bool, Double) -> Void) {
        self.overlay = overlay
        self.apply = apply
        _style = State(initialValue: overlay.style)
        _soundOn = State(initialValue: !overlay.isMuted)
        _volume = State(initialValue: overlay.volume)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(tr("Overlay", "오버레이")).font(.headline)
            slider(tr("Opacity", "투명도"), value: $style.opacity, range: 0...1, format: { "\(Int($0 * 100))%" })
            slider(tr("Size", "크기"), value: $style.scale, range: OverlayStyle.scaleRange, format: { "\(Int($0 * 100))%" })
            slider(tr("Horizontal", "가로 위치"), value: $style.centerX, range: 0...1, format: { "\(Int($0 * 100))%" })
            slider(tr("Vertical", "세로 위치"), value: $style.centerY, range: 0...1, format: { "\(Int($0 * 100))%" })
            Toggle(tr("Overlay sound on", "오버레이 소리 켜기"), isOn: $soundOn)
            if soundOn { slider(tr("Volume", "볼륨"), value: $volume, range: 0...2, format: { "\(Int($0 * 100))%" }) }
            Button(tr("Apply", "적용")) { apply(style, !soundOn, volume); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyOverlay")
        }
        .padding(22)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).font(.subheadline)
            Slider(value: value, in: range)
            Text(format(value.wrappedValue)).font(.subheadline.monospacedDigit()).frame(width: 48, alignment: .trailing)
        }
    }
}


/// The selected overlay's frame on the preview: drag it to move, pinch it to resize. The picture follows when the finger lifts
/// (one undo step); while the finger is down the frame shows where it will be.
struct OverlayHandles: View {
    let model: EditorModel
    @State private var live: OverlayStyle?
    @State private var dragStart: OverlayStyle?
    @State private var pinchStart: OverlayStyle?

    var body: some View {
        GeometryReader { geo in
            if let overlay = model.selectedOverlay, let canvas = model.canvasDisplaySize, let size = model.displaySize(of: overlay.clipID),
               model.time.seconds >= overlay.timelineStart.seconds - 0.001, model.time.seconds <= overlay.timelineEnd.seconds {
                let style = live ?? overlay.style
                // the canvas as it sits in the preview (fitted, centred), and the overlay's frame in it
                let fit = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
                let cw = canvas.width * fit, ch = canvas.height * fit
                let origin = CGPoint(x: (geo.size.width - cw) / 2, y: (geo.size.height - ch) / 2)
                let perPixel = min(canvas.width / size.width, canvas.height / size.height) * style.scale * fit
                let w = size.width * perPixel, h = size.height * perPixel
                Rectangle()
                    .strokeBorder(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.yellow.opacity(0.08))
                    .frame(width: w, height: h)
                    .contentShape(Rectangle())
                    .position(x: origin.x + style.centerX * cw, y: origin.y + style.centerY * ch)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                if dragStart == nil { dragStart = overlay.style; if model.isPlaying { model.pause() } }
                                var next = dragStart ?? overlay.style
                                next.centerX = dragStart!.centerX + Double(value.translation.width / cw)
                                next.centerY = dragStart!.centerY + Double(value.translation.height / ch)
                                live = OverlayStyle(opacity: next.opacity, scale: next.scale, centerX: next.centerX, centerY: next.centerY)
                            }
                            .onEnded { _ in
                                if let live { model.applyOverlayStyle(live) }
                                live = nil; dragStart = nil
                            }
                    )
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                if pinchStart == nil { pinchStart = overlay.style; if model.isPlaying { model.pause() } }
                                let base = pinchStart ?? overlay.style
                                live = OverlayStyle(opacity: base.opacity, scale: base.scale * Double(value.magnification), centerX: (live ?? base).centerX, centerY: (live ?? base).centerY)
                            }
                            .onEnded { _ in
                                if let live { model.applyOverlayStyle(live) }
                                live = nil; pinchStart = nil
                            }
                    )
                    .accessibilityIdentifier("overlayFrame")
            }
        }
    }
}


/// Volume and fades of the selected sound on the audio track.
struct AudioSheet: View {
    let clip: AudioClip
    let apply: (Double, Double, Double) -> Void
    @State private var volume: Double
    @State private var fadeIn: Double
    @State private var fadeOut: Double
    @Environment(\.dismiss) private var dismiss

    init(clip: AudioClip, apply: @escaping (Double, Double, Double) -> Void) {
        self.clip = clip
        self.apply = apply
        _volume = State(initialValue: clip.volume)
        _fadeIn = State(initialValue: clip.fadeIn)
        _fadeOut = State(initialValue: clip.fadeOut)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(clip.displayName).font(.headline).lineLimit(1)
            row(tr("Volume", "볼륨"), value: $volume, range: 0...2, format: { "\(Int($0 * 100))%" })
            row(tr("Fade in", "페이드 인"), value: $fadeIn, range: 0...3, format: { String(format: "%.1f s", $0) })
            row(tr("Fade out", "페이드 아웃"), value: $fadeOut, range: 0...3, format: { String(format: "%.1f s", $0) })
            Text(tr("The sound is mixed into the video when you export; the picture stays untouched.", "내보낼 때 영상에 소리가 섞입니다. 영상은 그대로 유지됩니다.")).font(.footnote).foregroundStyle(.secondary)
            Button(tr("Apply", "적용")) { apply(volume, fadeIn, fadeOut); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyAudio")
        }
        .padding(22)
    }

    private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).font(.subheadline)
            Slider(value: value, in: range)
            Text(format(value.wrappedValue)).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
    }
}
