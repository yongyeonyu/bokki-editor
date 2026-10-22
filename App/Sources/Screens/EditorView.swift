import BOKKICore
import Photos
import PhotosUI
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
    @State private var showImagePicker = false
    @State private var pickedImage: PhotosPickerItem?
    @State private var showImageFiles = false
    @State private var showSubtitleSheet = false
    @State private var showSRTImport = false
    @State private var dissolveSpot: EditorModel.DissolveSpot?
    @State private var confirmRevert = false
    @State private var viewportWidth: CGFloat = 0
    @State private var pageOffset: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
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
        .preferredColorScheme(.dark)
        .task {
            await model.load()
            let args = CommandLine.arguments
            if args.contains("-demo") { await model.runDemo() }
            if args.contains("-speed2") { model.applyDemoAdjustments() }
            if args.contains(where: { $0 == "-layers" || $0.hasPrefix("-layers=") }) { await model.addDemoLayers(library: library) }
            if args.contains("-playtest") { await model.runPlayTest() }
            if args.contains("-burn") { model.burnSubtitles = true }   // the export harness burns the subtitles in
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
        .photosPicker(isPresented: $showImagePicker, selection: $pickedImage, matching: .images)
        .onChange(of: pickedImage) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { await model.addImageOverlay(data: data, name: tr("Photo", "사진")) }
                pickedImage = nil
            }
        }
        .fileImporter(isPresented: $showImageFiles, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) { await model.addImageOverlay(data: data, name: url.deletingPathExtension().lastPathComponent) }
            }
        }
        .fileImporter(isPresented: $showSRTImport, allowedContentTypes: [UTType(filenameExtension: "srt") ?? .plainText, .plainText]) { result in
            if case .success(let url) = result { model.importSRT(from: url) }
        }
        .sheet(isPresented: $showSubtitleSheet, onDismiss: { model.endSheetEdit(keep: true); leaveClipTools() }) {
            if let subtitle = model.selectedSubtitle {
                SubtitleSheet(text: subtitle.text, style: model.subtitleStyle(for: subtitle), apply: { text, style in model.applySubtitle(text: text, style: style) },
                              saveDefault: { model.saveSubtitleDefault($0) },
                              cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .presentationDetents([.height(420), .large])
            }
        }
        .onChange(of: model.propertiesRequest) { _, kind in
            guard let kind else { return }
            switch kind { case .subtitle: showSubtitleSheet = true; case .audio: showAudioSheet = true; case .overlay: showOverlaySheet = true }
            model.propertiesRequest = nil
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
        .sheet(isPresented: $showAudioSheet, onDismiss: { model.endSheetEdit(keep: true); leaveClipTools() }) {
            if let clip = model.selectedAudio {
                AudioSheet(clip: clip, apply: { volume, fadeIn, fadeOut in model.applyAudioLook(volume: volume, fadeIn: fadeIn, fadeOut: fadeOut) },
                           cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .presentationDetents([.height(330)])
            }
        }
        .sheet(isPresented: $showOverlaySheet, onDismiss: { model.endSheetEdit(keep: true); leaveClipTools() }) {
            if let overlay = model.selectedOverlay {
                OverlaySheet(overlay: overlay, apply: { style, muted, volume in model.applyOverlaySettings(style, muted: muted, volume: volume) },
                             cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .presentationDetents([.height(460)])
            }
        }
        .sheet(isPresented: $showGapSheet) {
            GapSheet { seconds in model.addGap(seconds: seconds) }
                .presentationDetents([.height(250)])
        }
        .sheet(isPresented: $showAdjust, onDismiss: { model.endSheetEdit(keep: true); leaveClipTools() }) {
            if let cut = model.targetCut {
                AdjustSheet(cut: cut, apply: { speed, volume, muted, fadeIn, fadeOut in model.adjustTarget(speed: speed, volume: volume, muted: muted, fadeIn: fadeIn, fadeOut: fadeOut) },
                            cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
            }
        }
        .sheet(isPresented: $model.showStartCanvas) { CanvasStartSheet(model: model) }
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
            controlsRow
            ClipStrip(model: model, onAdd: nil)
            timelineArea
            toolbar
        }
        .background(Color.black.ignoresSafeArea())
    }

    /// True while the second-level tool row (split, speed, delete…) is shown instead of the main one: exactly while something
    /// is selected. Finishing a sheet or tapping empty space clears the selection, and the main row is back.
    private var clipTools: Bool {
        model.selectedCutID != nil || model.selectedGapCutID != nil || model.selectedLayer != nil
    }

    // MARK: - Pieces

    /// Close on the left; on the right the frame chip (shape and size), More, and the blue Export pill.
    private var topBar: some View {
        let empty = model.project.clips.isEmpty
        return HStack(spacing: 8) {
            // every edit is saved by itself: closing keeps it and starts the next one empty
            Button { model.autosaveNow(); onClose() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
            }
            .tint(.white)
            .accessibilityLabel(tr("Close", "닫기"))
            Spacer()
            if !empty {
                // the grid over the preview: off, thirds, quarters, sixths, centre cross
                Button { model.cycleGrid() } label: {
                    Image(systemName: model.grid == .off ? "grid" : (model.grid == .cross ? "plus" : "grid"))
                        .font(.system(size: 16, weight: .medium)).frame(width: 36, height: 36)
                        .foregroundStyle(model.grid == .off ? Color.white.opacity(0.6) : Color.white)
                        .overlay(alignment: .bottomTrailing) {
                            if model.grid != .off {
                                Text(gridLabel).font(.system(size: 8, weight: .bold)).foregroundStyle(.black)
                                    .padding(.horizontal, 3).background(Color.white, in: Capsule()).offset(x: 2, y: -4)
                            }
                        }
                }
                .accessibilityLabel(tr("Grid", "그리드"))
                .accessibilityValue(gridLabel)
            }
            Menu {
                Button { showAddClips = true } label: { Label(tr("Add videos", "영상 추가"), systemImage: "plus.rectangle.on.rectangle") }
                Button { Task { await model.saveCurrentFrame() } } label: { Label(tr("Save frame as photo", "현재 프레임을 사진으로 저장"), systemImage: "camera.viewfinder") }
                if !empty { Button { model.showStartCanvas = true } label: { Label(tr("Frame shape and size…", "화면 비율·크기…"), systemImage: "aspectratio") } }
                if !empty { Button { model.autosaveNow(); onClose() } label: { Label(tr("Start a new edit", "새 편집 시작"), systemImage: "square.and.pencil") } }
                if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                Divider()
                Button(role: .destructive) { confirmRevert = true } label: { Label(tr("Revert to original", "원본으로 되돌리기"), systemImage: "arrow.counterclockwise") }
                    .disabled(model.project.cuts.count == model.project.clips.count && !model.project.cuts.contains { $0.isDeleted || $0.needsRender || $0.transitionOut != nil })
            } label: {
                Image(systemName: "gearshape").font(.system(size: 17, weight: .medium)).frame(width: 36, height: 36)
            }
            .tint(.white)
            .accessibilityLabel(tr("More", "더 보기"))
            if !empty {
                Button { model.showStartCanvas = true } label: {
                    HStack(spacing: 3) {
                        Text(frameChipTitle).font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 30)
                    .background(Color.white.opacity(0.12), in: Capsule())
                }
                .accessibilityLabel(tr("Frame shape and size", "화면 비율·크기"))
            }
            // Export is on the bar, not in the menu: it is what the edit is for
            Button { Task { await model.openOutputOptions() } } label: {
                Text(tr("Export", "내보내기")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Color.accentColor, in: Capsule())
            }
            .opacity(model.project.hasKeptCuts ? 1 : 0.35).disabled(!model.project.hasKeptCuts)
            .accessibilityIdentifier("exportVideo")
        }
        .padding(.horizontal, 8)
        .frame(height: 48)
    }

    private var gridLabel: String {
        switch model.grid { case .off: tr("Off", "끔"); case .thirds: "3×3"; case .quarters: "4×4"; case .sixths: "6×6"; case .cross: "+" }
    }

    /// What the frame chip says: the output preset or the video's own size, like "1080P" / "4K".
    private var frameChipTitle: String {
        if let info = model.currentInfo, model.isOutputOriginal { return Self.shortSize(info.size) }
        switch model.outputPreset {
        case .hd1080: return "1080P"
        case .hd720: return "720P"
        case .small: return tr("Small", "작은 용량")
        case .original: return model.currentInfo.map { Self.shortSize($0.size) } ?? tr("Original", "원본")
        }
    }

    /// "3840×2160" → "4K", "1920×1080" → "1080P", otherwise the height with a P.
    static func shortSize(_ size: String) -> String {
        let numbers = size.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count >= 2 else { return size }
        let short = min(numbers[0], numbers[1])
        if max(numbers[0], numbers[1]) >= 3800 { return "4K" }
        return "\(short)P"
    }

    /// The name, size, frame rate, sound and bit rate of the video under the playhead (for the UI tests and VoiceOver).
    private var infoLine: some View {
        Group {
            if let info = model.currentInfo {
                Text("\(info.name) · \(info.size) · \(info.frameRate) · \(info.audio)")
            } else {
                Text(tr("Add a video to start", "영상을 추가해 시작하세요"))
            }
        }
        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        .accessibilityIdentifier("videoInfo")
    }

    /// The preview pages by swipe: between the videos of a project, or through the album for a single video.
    private var pagesBySwipe: Bool { (model.clipOrder.count > 1 || onAlbumStep != nil) && model.selectedLayer == nil }

    @State private var showFullScreen = false

    private var preview: some View {
        ZStack {
            Color.black
            if model.project.clips.isEmpty {
                // nothing added yet: the + adds videos (the app starts here)
                Button { showAddClips = true } label: {
                    VStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 44, weight: .light))
                        Text(tr("Add videos", "영상 추가")).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 170, height: 170)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 26))
                }
                .accessibilityIdentifier("addFirstVideos")
            } else {
                PlayerView(player: model.player)
                SubtitleOverlay(model: model)
                OverlayHandles(model: model)
            }
            if let toast = model.toast {
                VStack {
                    Spacer()
                    Label { Text(toast) } icon: { if model.toastIsError { Image(systemName: "exclamationmark.triangle.fill") } }
                        .font(.footnote).padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(Color.white)
                        .background(model.toastIsError ? AnyShapeStyle(Color.red.opacity(0.85)) : AnyShapeStyle(Color.white.opacity(0.18)), in: Capsule())
                        .padding(.bottom, 10)
                        .accessibilityIdentifier("toast")
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .trailing) {
            if !model.project.clips.isEmpty { VolumeBar(volume: deviceVolume, muted: $model.isMuted).padding(.trailing, 8) }
        }
        .background(HiddenVolumeView(volume: deviceVolume).frame(width: 1, height: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(x: pageOffset)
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
        // the empty preview collapses into its + button for accessibility: keep that button's name, not the preview's
        .accessibilityIdentifier(model.project.clips.isEmpty ? "addFirstVideos" : "preview")
        .fullScreenCover(isPresented: $showFullScreen) { FullScreenPreview(model: model) { showFullScreen = false } }
    }

    /// The time of the playhead over the length of the edit, like 00:03 / 00:12. (The exact/re-encoded split is in the export sheet.)
    private var timeBadge: some View {
        HStack(spacing: 3) {
            Text(Self.clock(model.time)).foregroundStyle(.white)
            Text("/").foregroundStyle(.white.opacity(0.4))
            Text(Self.clock(model.duration)).foregroundStyle(.white.opacity(0.6))
            if let cut = model.targetCut, cut.isDeleted { Text(tr("Deleted", "삭제됨")).font(.caption2.weight(.bold)).foregroundStyle(.red) }
        }
        .font(.system(size: 12, weight: .medium, design: .monospaced))
        .accessibilityLabel(formatTime(model.time))
        .accessibilityIdentifier("timeBadge")
    }

    /// mm:ss, as a phone editor shows the playhead (the frame-exact time is the badge's accessibility label).
    static func clock(_ t: CMTime) -> String {
        let s = max(Int(t.seconds.rounded(.down)), 0)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// Under the preview: the time on the left, the transport in the middle (« ‹ ▶ › »: previous / next cut, one frame back /
    /// forward, play), undo, redo and full screen on the right.
    private var controlsRow: some View {
        ZStack {
            HStack {
                if model.project.clips.isEmpty { infoLine } else { timeBadge }
                Spacer()
                HStack(spacing: 0) {
                    Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 14, weight: .medium)).frame(width: 32, height: 44) }
                        .disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.3)
                        .accessibilityLabel(tr("Undo", "되돌리기"))
                    Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward").font(.system(size: 14, weight: .medium)).frame(width: 32, height: 44) }
                        .disabled(!model.canRedo).opacity(model.canRedo ? 1 : 0.3)
                        .accessibilityLabel(tr("Redo", "다시 실행"))
                    if !model.project.clips.isEmpty {
                        Button { showFullScreen = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 44) }
                            .accessibilityLabel(tr("Full screen", "전체 화면"))
                            .accessibilityIdentifier("fullScreenButton")
                    }
                }
            }
            HStack(spacing: 0) {
                Button { model.jumpCut(-1) } label: { Image(systemName: "backward.end.fill").font(.system(size: 12)).frame(width: 28, height: 44) }
                    .accessibilityLabel(tr("Previous clip", "이전 클립")).accessibilityIdentifier("clipBack")
                Button { model.stepFrame(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 26, height: 44) }
                    .accessibilityLabel(tr("Previous frame", "이전 프레임")).accessibilityIdentifier("frameBack")
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22)).frame(width: 44, height: 44)
                }
                .accessibilityLabel(model.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
                .accessibilityIdentifier("playPause")
                Button { model.stepFrame(1) } label: { Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).frame(width: 26, height: 44) }
                    .accessibilityLabel(tr("Next frame", "다음 프레임")).accessibilityIdentifier("frameForward")
                Button { model.jumpCut(1) } label: { Image(systemName: "forward.end.fill").font(.system(size: 12)).frame(width: 28, height: 44) }
                    .accessibilityLabel(tr("Next clip", "다음 클립")).accessibilityIdentifier("clipForward")
            }
        }
        .tint(.white)
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    /// The timeline with a + at the end of the picture track, and under it the rows for sound and text that are still empty.
    private var timelineArea: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                TimelineView(model: model, onDissolve: { dissolveSpot = $0 })
                    .overlay(alignment: .topLeading) { uiTestProbe }
                // the + that adds more videos to the project, at the end of the picture track (also on the empty rows below)
                Button { showAddClips = true } label: {
                    Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(.black)
                        .frame(width: 40, height: 40).background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                        .frame(width: 52, height: 44).contentShape(Rectangle())
                }
                .padding(.top, addTileTop)
                .accessibilityLabel(tr("Add videos", "영상 추가"))
                .accessibilityIdentifier("addVideosTile")
            }
            if !model.project.clips.isEmpty {
                // one empty segment per lane, starting at the playhead, where a new piece would go
                VStack(alignment: .leading, spacing: 4) {
                    emptySegmentRow(.overlay, tr("overlay", "오버레이"), "square.on.square")
                    emptySegmentRow(.audio, tr("sound", "소리"), "music.note")
                    emptySegmentRow(.subtitle, tr("subtitle", "자막"), "textformat")
                }
                .padding(.leading, max(CGFloat(model.viewportWidth) / 2 - 2, 0))
                .onChange(of: model.showAlbumForEmpty) { _, kind in
                    switch kind {
                    case .overlay: showAddOverlay = true
                    case .audio: showAddVideoSound = true
                    default: break
                    }
                    model.showAlbumForEmpty = nil
                }
            }
        }
        .padding(.leading, 12)
        .padding(.bottom, 8)
        .background(GeometryReader { geo in Color.clear.onAppear { fitOnce(geo.size.width) } })
        .confirmationDialog(tr("Audio", "오디오"), isPresented: $showAudioMenu, titleVisibility: .hidden) {
            Button(tr("Add music from Files…", "파일 앱에서 음악 추가…")) { showMusicPicker = true }
            Button(tr("Add sound of an album video…", "앨범 영상의 소리 추가…")) { model.pendingEmptySeconds = nil; showAddVideoSound = true }
            if model.selectedCutID != nil, model.targetCut?.isMuted != true {
                Button(tr("Detach sound of selected cut", "선택한 컷의 소리 분리")) { model.detachTargetCutSound() }
            }
        }
    }

    @State private var showAudioMenu = false

    /// Where the + sits: level with the picture track (under the ruler and the helper rows the timeline keeps space for).
    private var addTileTop: CGFloat {
        TimelineView.rulerHeight + TimelineView.bowTieRowHeight + TimelineView.speedLaneHeight
            + CGFloat(model.laneCount(.overlay)) * TimelineView.overlayLaneHeight + 6 + (TimelineView.stripHeight - 40) / 2
    }

    /// An empty segment on a lane: its + inserts it at once (a subtitle opens its text sheet, an overlay or sound asks for
    /// a video that takes the segment's length). The right end is a handle: drag it to change the length (0.5 s steps).
    private func emptySegmentRow(_ kind: LaneKind, _ title: String, _ symbol: String) -> some View {
        let seconds = model.emptySegmentSeconds(kind)
        let width = max(CGFloat(seconds * model.pointsPerSecond), 64)
        return HStack(spacing: 0) {
            Button {
                if model.insertEmptySegment(kind) != nil { showSubtitleSheet = true }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                    Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                    Text(String(format: "%.1f", seconds)).font(.system(size: 10, weight: .medium)).monospacedDigit()
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Add empty \(title)", "빈 \(title) 추가"))
            .accessibilityIdentifier("emptySegment-\(title)")
            Capsule().fill(Color.white.opacity(0.6)).frame(width: 3, height: 14)
                .padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                .gesture(DragGesture()
                    .onChanged { value in
                        let base = emptyDragBase[kind] ?? seconds
                        emptyDragBase[kind] = base
                        model.setEmptySegmentSeconds(kind, base + value.translation.width / model.pointsPerSecond)
                    }
                    .onEnded { _ in emptyDragBase[kind] = nil })
                .accessibilityLabel(tr("Change length", "길이 조절"))
        }
        .frame(width: width, height: 26, alignment: .leading)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
    }

    @State private var emptyDragBase: [LaneKind: Double] = [:]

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
        model.fit(width: width - 64)
    }

    /// Two levels, like a phone editor: the main row (Edit, Audio, Text, Overlay, Frame, Space) and, for a selected piece,
    /// its own row with a back arrow (Split, Speed/Volume, Delete, …).
    private var toolbar: some View {
        let empty = model.project.cuts.isEmpty
        // every item gets the same share of the width, so the gaps between the items are equal
        return HStack(spacing: 0) {
                if clipTools {
                    Button { leaveClipTools() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 56)
                    }
                    .tint(.white)
                    .accessibilityLabel(tr("Back", "뒤로"))
                    Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 28)
                    if model.selectedSubtitleID != nil {
                        tool("textformat", tr("Subtitle", "자막"), disabled: false) { showSubtitleSheet = true }
                        tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedSubtitle() }
                    } else if model.selectedAudioID != nil {
                        tool("slider.horizontal.3", tr("Sound", "소리"), disabled: false) { showAudioSheet = true }
                        tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedAudio() }
                    } else if model.selectedOverlayID != nil {
                        tool("slider.horizontal.3", tr("Overlay", "오버레이"), disabled: false) { showOverlaySheet = true }
                        tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedOverlay() }
                    } else if model.selectedGapCutID != nil {
                        tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedGap() }
                    } else {
                        tool("scissors", tr("Split", "분할"), disabled: false) { model.split() }
                        // Speed, volume and mute live in their own sheet (labelled Clip for the tests and VoiceOver)
                        tool("gauge.with.needle", tr("Speed/Volume", "속도·볼륨"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true, label: tr("Clip", "클립")) { showAdjust = true }
                        tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                             model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil) { model.toggleDeleteOfTarget() }
                        if model.selectedCutID != nil, model.project.cuts.filter({ !$0.isDeleted }).count >= 2 {
                            tool("arrow.up.square", tr("To overlay", "오버레이로"), disabled: false) { model.moveTargetCutToOverlay() }
                        }
                        if model.selectedCutID != nil, model.targetCut?.isMuted != true {
                            tool("speaker.wave.2.circle", tr("Detach sound", "소리 분리"), disabled: false) { model.detachTargetCutSound() }
                        }
                    }
                } else {
                    tool("scissors", tr("Edit", "편집"), disabled: empty) { model.selectCut(atTimeline: model.time) }
                    tool("music.note", tr("Audio", "오디오"), disabled: empty) { showAudioMenu = true }
                    Menu {
                        Button { _ = model.addSubtitle() } label: { Label(tr("Add subtitle", "자막 추가"), systemImage: "captions.bubble") }
                        Button { showSRTImport = true } label: { Label(tr("Import subtitles (.srt)…", "자막 가져오기 (.srt)…"), systemImage: "doc.text") }
                    } label: { toolLabel("textformat", tr("Text", "텍스트")) }
                        .tint(.white).disabled(empty).opacity(empty ? 0.35 : 1)
                    Menu {
                        Button { model.pendingEmptySeconds = nil; showAddOverlay = true } label: { Label(tr("Add overlay video…", "오버레이 영상 추가…"), systemImage: "rectangle.on.rectangle") }
                        Button { showImagePicker = true } label: { Label(tr("Add picture from Photos…", "앨범 사진 추가…"), systemImage: "photo") }
                        Button { showImageFiles = true } label: { Label(tr("Add picture from Files…", "파일 앱 이미지 추가…"), systemImage: "doc.richtext") }
                    } label: { toolLabel("square.on.square", tr("Overlay", "오버레이")) }
                        .tint(.white).disabled(empty).opacity(empty ? 0.35 : 1)
                        .accessibilityIdentifier("insertMenu")
                    tool("aspectratio", tr("Frame", "비율"), disabled: empty) { model.showStartCanvas = true }
                    tool("rectangle.dashed", tr("Space", "빈 구간"), disabled: empty) { showGapSheet = true }
                }
            }
            .padding(.horizontal, 6)
        // Frame stepping (VoiceOver adjusts the timeline by one frame) and fit-to-width have no buttons any more.
        .accessibilityAction(named: tr("Fit timeline", "타임라인 맞춤")) { model.fit(width: max(viewportWidth - 64, 100)) }
        .frame(height: 64)
        .background(Color.black)
    }

    private func leaveClipTools() {
        model.selectedCutID = nil
        model.selectedGapCutID = nil
        model.selectLayer(nil)
    }

    private func toolLabel(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 20))
            Text(title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).frame(height: 56)
    }

    private func tool(_ symbol: String, _ title: String, disabled: Bool, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { toolLabel(symbol, title) }
            .tint(.white)
            .disabled(disabled)
            .opacity(disabled ? 0.35 : 1)
            .accessibilityLabel(label ?? title)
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
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var fadeIn: Double
    @State private var fadeOut: Double
    @State private var speed: Double
    @State private var volume: Double
    @State private var muted: Bool

    private static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16]

    init(cut: Cut, apply: @escaping (Double, Double, Bool, Double, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.cut = cut
        self.apply = apply
        self.cancel = cancel
        self.done = done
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
                    Slider(value: $volume, in: Cut.volumeRange, step: 0.05, onEditingChanged: { if !$0 { push() } })
                        .disabled(muted)
                    Text(muted ? tr("Muted", "음소거") : "\(Int((volume * 100).rounded()))%")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(tr("Sound fade", "소리 페이드")) {
                    Slider(value: $fadeIn, in: Cut.fadeRange, step: 0.1, onEditingChanged: { if !$0 { push() } }).disabled(muted)
                    Text(tr("Fade in: ", "페이드 인: ") + String(format: "%.1f s", fadeIn)).font(.footnote).foregroundStyle(.secondary)
                    Slider(value: $fadeOut, in: Cut.fadeRange, step: 0.1, onEditingChanged: { if !$0 { push() } }).disabled(muted)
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
            .navigationTitle(tr("Clip", "클립"))
            .navigationBarTitleDisplayMode(.inline)
            // speed and mute show at once; sliders when the finger lifts
            .onChange(of: speed) { _, _ in push() }
            .onChange(of: muted) { _, _ in push() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "완료")) { push(); done(); dismiss() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func push() { apply(speed, volume, muted, fadeIn, fadeOut) }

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
                        Text(tr("Portrait", "세로")).tag(OutputSpec.Canvas.portrait)
                        Text("1:1").tag(OutputSpec.Canvas.square)
                        Text(tr("Landscape", "가로")).tag(OutputSpec.Canvas.landscape)
                    }
                    .pickerStyle(.segmented)
                    Text(model.outputCanvas == .original
                         ? tr("The video's own shape, as it was filmed.", "촬영한 그대로의 모양입니다.")
                         : tr("Portrait 9:16 · Landscape 16:9", "세로 9:16 · 가로 16:9"))
                        .font(.caption).foregroundStyle(.secondary)
                    if model.outputCanvas != .original {
                        Picker(tr("Picture", "화면 채우기"), selection: $model.outputFit) {
                            Text(tr("Fit (black bars)", "맞춤 (검은 여백)")).tag(OutputSpec.Fit.fit)
                            Text(tr("Fill (crop)", "채우기 (잘라냄)")).tag(OutputSpec.Fit.fill)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section(tr("Size and quality", "크기·화질")) {
                    Picker(tr("Frame rate", "프레임"), selection: $model.outputFrameRate) {
                        Text(tr("Original", "원본")).tag(Double?.none)
                        ForEach(model.frameRateChoices, id: \.self) { Text(EditorModel.frameRateLabel($0)).tag(Double?.some($0)) }
                    }
                    .pickerStyle(.menu)
                    Picker(tr("Size and quality", "크기·화질"), selection: $model.outputPreset) {
                        Text(tr("Original", "원본 그대로")).tag(OutputSpec.Preset.original)
                        Text("1080p").tag(OutputSpec.Preset.hd1080)
                        Text("720p").tag(OutputSpec.Preset.hd720)
                        Text(tr("Small file", "작은 용량")).tag(OutputSpec.Preset.small)
                    }
                    .pickerStyle(.segmented)
                }
                Section(tr("Length", "길이")) {
                    LabeledContent(tr("Total", "전체"), value: formatDuration(model.duration.seconds))
                    LabeledContent(tr("Kept", "남김"), value: formatDuration(model.project.keptDuration.seconds))
                }
                .font(.subheadline)
                if model.hasSubtitles {
                    Section(tr("Subtitles", "자막")) {
                        Toggle(tr("Burn into the video", "영상에 입히기"), isOn: $model.burnSubtitles)
                            .onChange(of: model.burnSubtitles) { _, _ in model.burnSubtitlesChosen = true }
                        if let srt = model.srtFileURL() { ShareLink(item: srt) { Label(tr("Share .srt file", "SRT 파일 공유"), systemImage: "square.and.arrow.up") } }
                    }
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
                        // what the line under each cut on the timeline means
                        HStack(spacing: 10) {
                            legend(Color(red: 0.0, green: 0.74, blue: 0.3), tr("copied", "그대로 복사"))
                            legend(.blue, tr("sound re-encoded", "소리만 재인코딩"))
                            legend(.orange, tr("re-encoded", "재인코딩"))
                        }
                        .font(.caption2).foregroundStyle(.secondary)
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

/// Shown when a new edit starts: match the first video (default) or choose the frame's shape and size. It sets the export defaults, which the Export sheet can still change.
struct CanvasStartSheet: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var matchFirst: Bool

    init(model: EditorModel) {
        self.model = model
        _matchFirst = State(initialValue: model.isOutputOriginal)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(tr("Match the first video", "첫 영상에 맞춤"), isOn: $matchFirst)
                }
                if !matchFirst {
                    Section(tr("Frame shape", "화면 비율")) {
                        Picker(tr("Frame shape", "화면 비율"), selection: $model.outputCanvas) {
                            Text(tr("Vertical 9:16", "세로 9:16")).tag(OutputSpec.Canvas.portrait)
                            Text(tr("Square 1:1", "정사각 1:1")).tag(OutputSpec.Canvas.square)
                            Text(tr("Horizontal 16:9", "가로 16:9")).tag(OutputSpec.Canvas.landscape)
                        }
                        .pickerStyle(.segmented)
                        Picker(tr("Picture", "화면 채우기"), selection: $model.outputFit) {
                            Text(tr("Fit (black bars)", "맞춤 (검은 여백)")).tag(OutputSpec.Fit.fit)
                            Text(tr("Fill (crop)", "채우기 (잘라냄)")).tag(OutputSpec.Fit.fill)
                        }
                        .pickerStyle(.segmented)
                    }
                    Section(tr("Frame rate", "프레임")) {
                        Picker(tr("Frame rate", "프레임"), selection: $model.outputFrameRate) {
                        Text(tr("Same as first video", "첫 영상과 같게")).tag(Double?.none)
                        ForEach(model.frameRateChoices, id: \.self) { Text(EditorModel.frameRateLabel($0)).tag(Double?.some($0)) }
                    }
                    .pickerStyle(.menu)
                    }
                    Section(tr("Resolution", "해상도")) {
                        Picker(tr("Resolution", "해상도"), selection: $model.outputPreset) {
                            Text("1080p").tag(OutputSpec.Preset.hd1080)
                            Text("720p").tag(OutputSpec.Preset.hd720)
                            Text(tr("Small file", "작은 용량")).tag(OutputSpec.Preset.small)
                        }
                        .pickerStyle(.segmented)
                    }
                    Text(tr("Everything is re-encoded into this frame on export. You can still change it in the Export sheet.", "내보낼 때 이 프레임으로 재인코딩합니다. 내보내기 시트에서 다시 바꿀 수 있습니다.")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(tr("The video keeps the first video's shape and size, and unchanged footage is copied exactly.", "첫 영상의 비율과 크기를 그대로 쓰고, 바뀌지 않는 영상은 그대로 복사합니다.")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(tr("New edit", "새 편집"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Start", "시작")) {
                        if matchFirst { model.outputCanvas = .original; model.outputPreset = .original; model.outputFrameRate = nil }
                        else {
                            if model.outputCanvas == .original { model.outputCanvas = .portrait }
                            if model.outputPreset == .original { model.outputPreset = .hd1080 }
                        }
                        dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private func legend(_ color: Color, _ text: String) -> some View {
    HStack(spacing: 4) { Capsule().fill(color).frame(width: 14, height: 3); Text(text) }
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
                if model.canSaveUnverified {
                    Text(tr("The video was made; only its check failed. It can be saved as it is, marked as not verified.", "영상은 만들어졌고 검증만 실패했습니다. 검증하지 않은 것으로 표시하고 그대로 저장할 수 있습니다."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(tr("Save without verifying", "검증 없이 저장")) { model.saveUnverifiedExport() }.buttonStyle(.bordered)
                }
                Button(tr("Close", "닫기")) { model.dismissExport() }.buttonStyle(.bordered)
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
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @State private var style: OverlayStyle
    @State private var soundOn: Bool
    @State private var volume: Double
    @Environment(\.dismiss) private var dismiss

    init(overlay: OverlayClip, apply: @escaping (OverlayStyle, Bool, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.overlay = overlay
        self.apply = apply
        self.cancel = cancel
        self.done = done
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
            DisclosureGroup(tr("Crop", "크롭")) {
                slider(tr("Left", "왼쪽"), value: $style.cropLeft, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Right", "오른쪽"), value: $style.cropRight, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Top", "위"), value: $style.cropTop, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Bottom", "아래"), value: $style.cropBottom, range: 0...0.8, format: { "\(Int($0 * 100))%" })
            }
            Toggle(tr("Overlay sound on", "오버레이 소리 켜기"), isOn: $soundOn)
            if soundOn { slider(tr("Volume", "볼륨"), value: $volume, range: 0...2, format: { "\(Int($0 * 100))%" }) }
            HStack {
                Button(tr("Reset", "초기화"), role: .destructive) { style = .default; soundOn = true; volume = 1; push() }.buttonStyle(.bordered)
                Spacer()
                Button(tr("Cancel", "취소")) { cancel(); dismiss() }.buttonStyle(.bordered)
                Button(tr("Done", "완료")) { push(); done(); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyOverlay")
            }
        }
        .padding(22)
        .onChange(of: soundOn) { _, _ in push() }
    }

    /// Changes show on the preview as they are made (sliders when the finger lifts).
    private func push() { apply(style, !soundOn, volume) }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).font(.subheadline)
            Slider(value: value, in: range, onEditingChanged: { if !$0 { push() } })
            Text(format(value.wrappedValue)).font(.subheadline.monospacedDigit()).frame(width: 48, alignment: .trailing)
        }
    }
}


/// The selected overlay's frame on the preview: drag the body to move it, pinch to resize, drag a corner handle to resize in proportion,
/// drag a side handle to stretch one way. The picture follows when the finger lifts (one undo step); while the finger is down the frame
/// shows where it will be.
struct OverlayHandles: View {
    let model: EditorModel
    @State private var live: OverlayStyle?
    @State private var dragStart: OverlayStyle?
    @State private var pinchStart: OverlayStyle?
    @State private var handleStart: (style: OverlayStyle, frame: CGRect)?
    @State private var guideX: CGFloat?
    @State private var guideY: CGFloat?

    private let handles: [(dx: Int, dy: Int)] = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]

    var body: some View {
        GeometryReader { geo in
            if let overlay = model.selectedOverlay, let canvas = model.canvasDisplaySize, let size = model.displaySize(of: overlay.clipID),
               model.time.seconds >= overlay.timelineStart.seconds - 0.001, model.time.seconds <= overlay.timelineEnd.seconds {
                let style = live ?? overlay.style
                let layout = Layout(canvas: canvas, picture: size, area: geo.size)
                let frame = layout.frame(for: style)
                ZStack {
                    if let guideX { Rectangle().fill(Color.cyan).frame(width: 1, height: layout.canvasRect.height).position(x: guideX, y: layout.canvasRect.midY) }
                    if let guideY { Rectangle().fill(Color.cyan).frame(width: layout.canvasRect.width, height: 1).position(x: layout.canvasRect.midX, y: guideY) }
                    Rectangle()
                        .strokeBorder(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(Color.yellow.opacity(0.08))
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                        .position(x: frame.midX, y: frame.midY)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named("overlayArea"))
                                .onChanged { value in
                                    if dragStart == nil { dragStart = overlay.style; if model.isPlaying { model.pause() } }
                                    let base = dragStart ?? overlay.style
                                    var next = base
                                    next.centerX = base.centerX + Double(value.translation.width / layout.canvasRect.width)
                                    next.centerY = base.centerY + Double(value.translation.height / layout.canvasRect.height)
                                    live = layout.snappedMove(next, guideX: &guideX, guideY: &guideY)
                                }
                                .onEnded { _ in
                                    if let live { model.applyOverlayStyle(live) }
                                    live = nil; dragStart = nil; guideX = nil; guideY = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    if pinchStart == nil { pinchStart = overlay.style; if model.isPlaying { model.pause() } }
                                    let base = pinchStart ?? overlay.style
                                    var next = live ?? base
                                    next.scale = base.scale * Double(value.magnification)
                                    live = next
                                }
                                .onEnded { _ in
                                    if let live { model.applyOverlayStyle(live) }
                                    live = nil; pinchStart = nil
                                }
                        )
                    // eight handles: corners keep the shape, sides stretch one way
                    ForEach(0..<handles.count, id: \.self) { index in
                        let h = handles[index]
                        let point = CGPoint(x: frame.midX + CGFloat(h.dx) * frame.width / 2, y: frame.midY + CGFloat(h.dy) * frame.height / 2)
                        Circle().fill(Color.white).overlay(Circle().stroke(Color.yellow, lineWidth: 2))
                            .frame(width: 14, height: 14)
                            .frame(width: 34, height: 34).contentShape(Rectangle())
                            .position(point)
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named("overlayArea"))
                                    .onChanged { value in
                                        if handleStart == nil { handleStart = (overlay.style, layout.frame(for: overlay.style)); if model.isPlaying { model.pause() } }
                                        guard let start = handleStart else { return }
                                        let startPoint = CGPoint(x: start.frame.midX + CGFloat(h.dx) * start.frame.width / 2, y: start.frame.midY + CGFloat(h.dy) * start.frame.height / 2)
                                        live = layout.resized(start.style, from: start.frame, handle: h, to: layout.snappedPoint(value.location, guideX: &guideX, guideY: &guideY), startPoint: startPoint)
                                    }
                                    .onEnded { _ in
                                        if let live { model.applyOverlayStyle(live) }
                                        live = nil; handleStart = nil; guideX = nil; guideY = nil
                                    }
                            )
                    }
                }
                .coordinateSpace(name: "overlayArea")
                .accessibilityIdentifier("overlayFrame")
            }
        }
    }

    /// Where the canvas (the video's frame) sits in the preview and how the overlay's frame follows from its style.
    struct Layout {
        let canvas: CGSize, picture: CGSize, area: CGSize
        var fit: CGFloat { min(area.width / canvas.width, area.height / canvas.height) }
        var canvasRect: CGRect {
            let w = canvas.width * fit, h = canvas.height * fit
            return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
        }
        /// Preview points per pixel of the overlay's own picture at scale 1 (the picture fitted into the canvas).
        var perPixel: CGFloat { min(canvas.width / picture.width, canvas.height / picture.height) * fit }
        func frame(for style: OverlayStyle) -> CGRect {
            let w = picture.width * perPixel * CGFloat(style.scale * style.stretchX), h = picture.height * perPixel * CGFloat(style.scale * style.stretchY)
            let c = canvasRect
            return CGRect(x: c.minX + c.width * CGFloat(style.centerX) - w / 2, y: c.minY + c.height * CGFloat(style.centerY) - h / 2, width: w, height: h)
        }
        /// Sticks the frame's edges and middle to the canvas's edges and middle when they come within a few points.
        func snappedMove(_ style: OverlayStyle, guideX: inout CGFloat?, guideY: inout CGFloat?) -> OverlayStyle {
            let f = frame(for: style), c = canvasRect, reach: CGFloat = 8
            var result = style
            let xs = [(c.minX, f.minX), (c.midX, f.midX), (c.maxX, f.maxX)].filter { abs($0.0 - $0.1) <= reach }.min { abs($0.0 - $0.1) < abs($1.0 - $1.1) }
            let ys = [(c.minY, f.minY), (c.midY, f.midY), (c.maxY, f.maxY)].filter { abs($0.0 - $0.1) <= reach }.min { abs($0.0 - $0.1) < abs($1.0 - $1.1) }
            if let xs { result.centerX += Double((xs.0 - xs.1) / c.width) }
            if let ys { result.centerY += Double((ys.0 - ys.1) / c.height) }
            if (xs?.0 != guideX) || (ys?.0 != guideY), xs != nil || ys != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            guideX = xs?.0; guideY = ys?.0
            return result
        }
        /// A dragged handle point sticks to the canvas's edges and middle lines.
        func snappedPoint(_ p: CGPoint, guideX: inout CGFloat?, guideY: inout CGFloat?) -> CGPoint {
            let c = canvasRect, reach: CGFloat = 8
            var q = p
            guideX = [c.minX, c.midX, c.maxX].first { abs($0 - p.x) <= reach }
            guideY = [c.minY, c.midY, c.maxY].first { abs($0 - p.y) <= reach }
            if let guideX { q.x = guideX }
            if let guideY { q.y = guideY }
            return q
        }
        func style(from frame: CGRect, base: OverlayStyle, stretchX: Double, stretchY: Double, scale: Double) -> OverlayStyle {
            let c = canvasRect
            var result = base
            result.scale = scale; result.centerX = Double((frame.midX - c.minX) / c.width); result.centerY = Double((frame.midY - c.minY) / c.height)
            result.stretchX = stretchX; result.stretchY = stretchY
            return result
        }
        /// A handle dragged to `point`: the opposite corner / side stays where it is. A corner keeps the picture's shape.
        func resized(_ base: OverlayStyle, from frame: CGRect, handle h: (dx: Int, dy: Int), to point: CGPoint, startPoint: CGPoint) -> OverlayStyle {
            let anchor = CGPoint(x: frame.midX - CGFloat(h.dx) * frame.width / 2, y: frame.midY - CGFloat(h.dy) * frame.height / 2)
            if h.dx != 0 && h.dy != 0 {
                let d0 = CGPoint(x: startPoint.x - anchor.x, y: startPoint.y - anchor.y), d = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
                let f = max((d.x * d0.x + d.y * d0.y) / (d0.x * d0.x + d0.y * d0.y), 0.05)
                let scale = min(max(base.scale * Double(f), OverlayStyle.scaleRange.lowerBound), OverlayStyle.scaleRange.upperBound)
                let real = CGFloat(scale / base.scale)
                let w = frame.width * real, hgt = frame.height * real
                let box = CGRect(x: h.dx > 0 ? anchor.x : anchor.x - w, y: h.dy > 0 ? anchor.y : anchor.y - hgt, width: w, height: hgt)
                return style(from: box, base: base, stretchX: base.stretchX, stretchY: base.stretchY, scale: scale)
            }
            if h.dx != 0 {
                let width = max(abs(point.x - anchor.x), 12)
                let stretch = min(max(base.stretchX * Double(width / frame.width), OverlayStyle.stretchRange.lowerBound), OverlayStyle.stretchRange.upperBound)
                let w = frame.width * CGFloat(stretch / base.stretchX)
                let box = CGRect(x: h.dx > 0 ? anchor.x : anchor.x - w, y: frame.minY, width: w, height: frame.height)
                return style(from: box, base: base, stretchX: stretch, stretchY: base.stretchY, scale: base.scale)
            }
            let height = max(abs(point.y - anchor.y), 12)
            let stretch = min(max(base.stretchY * Double(height / frame.height), OverlayStyle.stretchRange.lowerBound), OverlayStyle.stretchRange.upperBound)
            let hh = frame.height * CGFloat(stretch / base.stretchY)
            let box = CGRect(x: frame.minX, y: h.dy > 0 ? anchor.y : anchor.y - hh, width: frame.width, height: hh)
            return style(from: box, base: base, stretchX: base.stretchX, stretchY: stretch, scale: base.scale)
        }
    }
}


/// Volume and fades of the selected sound on the audio track.
struct AudioSheet: View {
    let clip: AudioClip
    let apply: (Double, Double, Double) -> Void
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @State private var volume: Double
    @State private var fadeIn: Double
    @State private var fadeOut: Double
    @Environment(\.dismiss) private var dismiss

    init(clip: AudioClip, apply: @escaping (Double, Double, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.clip = clip
        self.apply = apply
        self.cancel = cancel
        self.done = done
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
            HStack {
                Button(tr("Cancel", "취소")) { cancel(); dismiss() }.buttonStyle(.bordered)
                Button(tr("Done", "완료")) { apply(volume, fadeIn, fadeOut); done(); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyAudio")
            }
        }
        .padding(22)
    }

    private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).font(.subheadline)
            Slider(value: value, in: range, onEditingChanged: { if !$0 { apply(volume, fadeIn, fadeOut) } })
            Text(format(value.wrappedValue)).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
    }
}


/// The subtitle at the playhead, drawn on the preview where it will be burned into the video (top or bottom of the picture).
/// The subtitle at the playhead, drawn as the style says (and, when it is the selected one, dragged to move it, pinched to size it,
/// sticking to the grid and the canvas's middle and edges).
struct SubtitleOverlay: View {
    let model: EditorModel
    @State private var live: SubtitleStyle?
    @State private var dragStart: SubtitleStyle?
    @State private var pinchStart: SubtitleStyle?
    @State private var guideX: CGFloat?
    @State private var guideY: CGFloat?

    var body: some View {
        GeometryReader { geo in
            if let subtitle = model.subtitleAtPlayhead, !subtitle.isGap, !subtitle.text.isEmpty, let canvas = model.canvasDisplaySize {
                let style = live ?? model.subtitleStyle(for: subtitle)
                let fit = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
                let width = canvas.width * fit, height = canvas.height * fit
                let rect = CGRect(x: (geo.size.width - width) / 2, y: (geo.size.height - height) / 2, width: width, height: height)
                let selected = model.selectedSubtitleID == subtitle.id
                let lines = model.gridLines
                ZStack {
                    if !lines.isEmpty {
                        Canvas { context, _ in
                            for f in lines {
                                let x = rect.minX + rect.width * CGFloat(f), y = rect.minY + rect.height * CGFloat(f)
                                context.stroke(Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) }, with: .color(.white.opacity(0.45)), lineWidth: 0.8)
                                context.stroke(Path { $0.move(to: CGPoint(x: rect.minX, y: y)); $0.addLine(to: CGPoint(x: rect.maxX, y: y)) }, with: .color(.white.opacity(0.45)), lineWidth: 0.8)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    if let guideX { Rectangle().fill(Color.cyan).frame(width: 1, height: rect.height).position(x: guideX, y: rect.midY) }
                    if let guideY { Rectangle().fill(Color.cyan).frame(width: rect.width, height: 1).position(x: rect.midX, y: guideY) }
                    SubtitleText(text: subtitle.text, style: style, height: height)
                        .frame(maxWidth: width * 0.92)
                        .fixedSize()
                        .overlay {
                            if selected { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).padding(-3) }
                        }
                        .position(x: rect.minX + rect.width * CGFloat(style.centerX), y: rect.minY + rect.height * CGFloat(style.centerY))
                        .allowsHitTesting(selected)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    guard selected else { return }
                                    if dragStart == nil { dragStart = model.subtitleStyle(for: subtitle); if model.isPlaying { model.pause() } }
                                    let base = dragStart ?? style
                                    var next = base
                                    next.centerX = min(max(base.centerX + Double(value.translation.width / rect.width), 0), 1)
                                    next.centerY = min(max(base.centerY + Double(value.translation.height / rect.height), 0), 1)
                                    live = snapped(next, rect: rect, lines: lines)
                                }
                                .onEnded { _ in
                                    if let live { model.applySubtitleStyle(live) }
                                    live = nil; dragStart = nil; guideX = nil; guideY = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    guard selected else { return }
                                    if pinchStart == nil { pinchStart = model.subtitleStyle(for: subtitle); if model.isPlaying { model.pause() } }
                                    let base = pinchStart ?? style
                                    var next = live ?? base
                                    next.size = min(max(base.size * Double(value.magnification), SubtitleStyle.sizeRange.lowerBound), SubtitleStyle.sizeRange.upperBound)
                                    live = next
                                }
                                .onEnded { _ in
                                    if let live { model.applySubtitleStyle(live) }
                                    live = nil; pinchStart = nil
                                }
                        )
                }
                .accessibilityIdentifier("subtitlePreview")
            } else if let canvas = model.canvasDisplaySize, !model.gridLines.isEmpty {
                // the grid shows even without a subtitle under the playhead
                let fit = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
                let width = canvas.width * fit, height = canvas.height * fit
                let rect = CGRect(x: (geo.size.width - width) / 2, y: (geo.size.height - height) / 2, width: width, height: height)
                Canvas { context, _ in
                    for f in model.gridLines {
                        let x = rect.minX + rect.width * CGFloat(f), y = rect.minY + rect.height * CGFloat(f)
                        context.stroke(Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) }, with: .color(.white.opacity(0.45)), lineWidth: 0.8)
                        context.stroke(Path { $0.move(to: CGPoint(x: rect.minX, y: y)); $0.addLine(to: CGPoint(x: rect.maxX, y: y)) }, with: .color(.white.opacity(0.45)), lineWidth: 0.8)
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }

    /// The centre sticks to the grid lines, the canvas's middle and its edges when it comes within a few points.
    private func snapped(_ style: SubtitleStyle, rect: CGRect, lines: [Double]) -> SubtitleStyle {
        let reach: CGFloat = 8
        let targets = Set(lines + [0, 0.5, 1]).sorted()
        var result = style
        let px = rect.minX + rect.width * CGFloat(style.centerX), py = rect.minY + rect.height * CGFloat(style.centerY)
        let sx = targets.map { (f: $0, x: rect.minX + rect.width * CGFloat($0)) }.filter { abs($0.x - px) <= reach }.min { abs($0.x - px) < abs($1.x - px) }
        let sy = targets.map { (f: $0, y: rect.minY + rect.height * CGFloat($0)) }.filter { abs($0.y - py) <= reach }.min { abs($0.y - py) < abs($1.y - py) }
        if let sx { result.centerX = sx.f }
        if let sy { result.centerY = sy.f }
        if (sx?.x != guideX) || (sy?.y != guideY), sx != nil || sy != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        guideX = sx?.x; guideY = sy?.y
        return result
    }
}

/// The subtitle's text as its style draws it: the font (bold, a device family), the dark box, the black outline.
struct SubtitleText: View {
    let text: String
    let style: SubtitleStyle
    /// Height of the canvas in preview points (the letter size is a fraction of it).
    let height: CGFloat

    var body: some View {
        let size = max(height * style.size, 8)
        let font: Font = style.font.map { Font.custom($0, size: size) } ?? .system(size: size)
        let weight: Font.Weight = style.bold ? .bold : .semibold
        let outline = CGFloat(style.outline) * size
        ZStack {
            if outline > 0 {
                // the outline: the same text in black, offset around the letters
                ForEach(0..<8, id: \.self) { k in
                    let angle = Double(k) * .pi / 4
                    Text(text).font(font).fontWeight(weight).multilineTextAlignment(.center).foregroundStyle(.black)
                        .offset(x: outline * CGFloat(cos(angle)), y: outline * CGFloat(sin(angle)))
                }
            }
            Text(text).font(font).fontWeight(weight).multilineTextAlignment(.center).foregroundStyle(.white)
        }
        .padding(.horizontal, size * 0.5).padding(.vertical, size * 0.25)
        .background(style.background ? Color.black.opacity(0.6) : Color.clear, in: RoundedRectangle(cornerRadius: size * 0.25))
    }
}

/// The text and look of one subtitle: text (with a line-break button), size, background, outline and its width, bold, font,
/// position; "save as default" makes this look the default for new subtitles.
struct SubtitleSheet: View {
    @State private var text: String
    @State private var style: SubtitleStyle
    let apply: (String, SubtitleStyle) -> Void
    var saveDefault: ((SubtitleStyle) -> Void)? = nil
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool

    init(text: String, style: SubtitleStyle, apply: @escaping (String, SubtitleStyle) -> Void, saveDefault: ((SubtitleStyle) -> Void)? = nil,
         cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        _text = State(initialValue: text); _style = State(initialValue: style)
        self.apply = apply; self.saveDefault = saveDefault; self.cancel = cancel; self.done = done
    }

    private static let fonts: [String] = UIFont.familyNames.sorted()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(tr("Cancel", "취소")) { cancel(); dismiss() }.foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(tr("Subtitle", "자막")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { push(); done(); dismiss() } label: {
                    Text(tr("Done", "완료")).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 32).background(Color.accentColor, in: Capsule())
                }
                .accessibilityIdentifier("applySubtitle")
            }
            .padding(.horizontal, 16).frame(height: 52)
            ScrollView {
                VStack(spacing: 14) {
                    TextField(tr("Enter subtitle", "자막 입력"), text: $text, axis: .vertical)
                        .font(.system(size: 20, weight: .medium))
                        .lineLimit(2...6)
                        .focused($editing)
                        .padding(14)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("subtitleText")
                    HStack(spacing: 14) {
                        Button { text += "\n"; editing = true } label: {
                            Label(tr("Line break", "줄바꿈"), systemImage: "return").font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 12).frame(height: 36).background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .tint(.white)
                        .accessibilityIdentifier("subtitleLineBreak")
                        Image(systemName: "textformat.size.smaller").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        Slider(value: $style.size, in: SubtitleStyle.sizeRange).tint(.white).accessibilityLabel(tr("Size", "크기"))
                        Image(systemName: "textformat.size.larger").font(.system(size: 17)).foregroundStyle(.white.opacity(0.6))
                    }
                    // look
                    HStack(spacing: 10) {
                        chip(tr("Background", "배경"), on: style.background) { style.background.toggle() }
                        chip(tr("Outline", "테두리"), on: style.outline > 0) { style.outline = style.outline > 0 ? 0 : 0.06 }
                        chip(tr("Bold", "진하게"), on: style.bold) { style.bold.toggle() }
                        Spacer()
                    }
                    if style.outline > 0 {
                        HStack(spacing: 10) {
                            Text(tr("Outline width", "테두리 굵기")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                            Slider(value: $style.outline, in: 0.02...SubtitleStyle.outlineRange.upperBound).tint(.white)
                        }
                    }
                    HStack(spacing: 10) {
                        Text(tr("Font", "폰트")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                        Menu {
                            Button(tr("System", "기본")) { style.font = nil }
                            ForEach(Self.fonts, id: \.self) { name in Button(name) { style.font = name } }
                        } label: {
                            HStack(spacing: 4) {
                                Text(style.font ?? tr("System", "기본")).font(style.font.map { Font.custom($0, size: 14) } ?? .system(size: 14)).lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10))
                            }
                            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 34).background(Color.white.opacity(0.12), in: Capsule())
                        }
                        Spacer()
                    }
                    // position: offsets from the centre of the picture, in percent
                    HStack(spacing: 10) {
                        Text(tr("Position", "위치")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                        Stepper(value: Binding(get: { Int(((style.centerX - 0.5) * 100).rounded()) }, set: { style.centerX = min(max(0.5 + Double($0) / 100, 0), 1) }), in: -50...50) {
                            Text("X \(Int(((style.centerX - 0.5) * 100).rounded()))%").font(.system(size: 13, design: .monospaced))
                        }
                        Stepper(value: Binding(get: { Int(((style.centerY - 0.5) * 100).rounded()) }, set: { style.centerY = min(max(0.5 + Double($0) / 100, 0), 1) }), in: -50...50) {
                            Text("Y \(Int(((style.centerY - 0.5) * 100).rounded()))%").font(.system(size: 13, design: .monospaced))
                        }
                    }
                    .font(.system(size: 13))
                    Text(tr("Drag the subtitle on the preview to move it; pinch to size it.", "미리보기에서 자막을 끌어 옮기고, 두 손가락으로 크기를 바꿀 수 있습니다."))
                        .font(.caption).foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 10) {
                        if let saveDefault {
                            Button { saveDefault(style) } label: {
                                Label(tr("Save as default", "기본값으로 저장"), systemImage: "pin").font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 12).frame(height: 34).background(Color.white.opacity(0.12), in: Capsule())
                            }
                            .tint(.white)
                        }
                        Button { style = SubtitleStyle.default } label: {
                            Label(tr("Reset", "기본값으로"), systemImage: "arrow.counterclockwise").font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 12).frame(height: 34).background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .tint(.white)
                        Spacer()
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { editing = true }
        // the preview shows the text and look as they change
        .onChange(of: text) { _, _ in push() }
        .onChange(of: style) { _, _ in push() }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 12).frame(height: 32).background(on ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
    }

    private func push() { apply(text, style) }
}
