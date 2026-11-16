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
    @Environment(AppSettings.self) private var settings
    @State private var showAddClips = CommandLine.arguments.contains("-home")   // `-home` opens the album straight away (screenshots)
    /// Adding the bundled sample videos (they go into Photos first, which takes a moment).
    @State private var addingSamples = false
    @State private var showAdjust = false
    @State private var showPicture = false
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
            // the task runs again when the editor reappears (after a full-screen cover): the loaded project stays as it is
            guard model.loadState != .ready else { return }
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
        .sheet(isPresented: $showPicture) {
            PictureSheet(model: model).presentationDetents([.height(380)])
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

    /// Close on the left; on the right the frame chip (shape and size), the grid, More,
    /// and the blue Export pill. Everything here is a component from the design system.
    private var topBar: some View {
        let empty = model.project.clips.isEmpty
        return HStack(spacing: BKSpacing.sm) {
            // every edit is saved by itself: closing keeps it and starts the next one empty
            BKIconButton(systemImage: "xmark", style: .plain, accessibilityLabel: tr("Close", "닫기")) {
                // a running export belongs to this project: it stops with the editor (a save to Photos already under way finishes)
                model.autosaveNow(); model.cancelExport(); onClose()
            }
            if !empty {
                BKChip(title: frameChipTitle, systemImage: "chevron.down", imagePlacement: .trailing) { model.showStartCanvas = true }
                    .accessibilityLabel(tr("Frame shape and size", "화면 비율·크기"))
            }
            Spacer()
            if !empty {
                // the grid over the preview: off, thirds, quarters, sixths, centre cross
                BKIconButton(systemImage: model.grid == .off ? "grid" : (model.grid == .cross ? "plus" : "grid"),
                             size: BKHit.iconDense, style: .plain, isActive: model.grid != .off,
                             accessibilityLabel: tr("Grid", "그리드"), accessibilityValue: gridLabel) {
                    model.cycleGrid()
                }
                .overlay(alignment: .bottomTrailing) {
                    if model.grid != .off {
                        Text(gridLabel).font(.system(size: 8, weight: .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 3).background(Color.white, in: Capsule()).offset(x: 2, y: -4)
                    }
                }
            }
            Menu {
                Button { addFlow { showAddClips = true } } label: { Label(tr("Add videos", "영상 추가"), systemImage: "plus.rectangle.on.rectangle") }
                Button { Task { await model.saveCurrentFrame() } } label: { Label(tr("Save frame as photo", "현재 프레임을 사진으로 저장"), systemImage: "camera.viewfinder") }
                if !empty { Button { model.showStartCanvas = true } label: { Label(tr("Frame shape and size…", "화면 비율·크기…"), systemImage: "aspectratio") } }
                Divider()
                if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                Divider()
                Button(role: .destructive) { confirmRevert = true } label: { Label(tr("Revert to original", "원본으로 되돌리기"), systemImage: "arrow.counterclockwise") }
                    .disabled(model.project.cuts.count == model.project.clips.count && !model.project.cuts.contains { $0.isDeleted || $0.needsRender || $0.transitionOut != nil })
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18, weight: .medium))
                    .frame(width: BKHit.iconDense, height: BKHit.iconDense)
            }
            .tint(.white)
            .accessibilityLabel(tr("More", "더 보기"))
            // Export is on the bar, not in the menu: it is what the edit is for
            BKPrimaryButton(title: tr("Export", "내보내기"), size: .compact, fillsWidth: false,
                            isEnabled: model.project.hasKeptCuts, accessibilityID: "exportVideo") {
                Task { await model.openOutputOptions() }
            }
        }
        .padding(.horizontal, BKSpacing.sm)
        .frame(height: BKLayout.topBar)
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
                // nothing added yet: the + adds videos (the app starts here); without videos of your own, the samples
                VStack(spacing: 18) {
                    Button { addFlow { showAddClips = true } } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 44, weight: .light))
                            Text(tr("Add videos", "영상 추가")).font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(width: 170, height: 170)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 26))
                    }
                    .accessibilityIdentifier("addFirstVideos")
                    Button { addFlow { trySamples() } } label: {
                        HStack(spacing: 6) {
                            if addingSamples { ProgressView().tint(.white) } else { Image(systemName: "sparkles") }
                            Text(tr("Try with sample videos", "샘플 영상으로 해 보기"))
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .disabled(addingSamples)
                    .accessibilityHint(tr("Adds six short sample videos to Photos and opens them here.",
                                          "샘플 영상 6개를 사진 앱에 넣고 여기서 엽니다."))
                    .accessibilityIdentifier("trySamples")
                }
            } else {
                PlayerView(player: model.player)
                SubtitleOverlay(model: model)
                OverlayHandles(model: model)
            }
            if let toast = model.toast {
                VStack {
                    Spacer()
                    BKToast(text: toast, isError: model.toastIsError)
                        .padding(.bottom, 10)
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
        // Empty, the preview holds two buttons (the + and the samples). Accessibility actions or an identifier on the
        // container would fold it into one element and hide both buttons, so the preview gets them only once it
        // shows a video.
        .previewAccessibility(!model.project.clips.isEmpty, next: { _ = model.stepClip(1) }, previous: { _ = model.stepClip(-1) })
        .fullScreenCover(isPresented: $showFullScreen) { FullScreenPreview(model: model) { showFullScreen = false } }
    }

    /// The time of the playhead over the length of the edit, like 00:03 / 00:12, counted in the edit (deleted footage is not counted).
    /// (The exact/re-encoded split is in the export sheet.)
    private var timeBadge: some View {
        HStack(spacing: 3) {
            Text(Self.clock(model.editTime)).foregroundStyle(.white)
            Text("/").foregroundStyle(.white.opacity(0.4))
            Text(Self.clock(model.editDuration)).foregroundStyle(.white.opacity(0.6))
            if let cut = model.targetCut, cut.isDeleted { Text(tr("Deleted", "삭제됨")).font(.caption2.weight(.bold)).foregroundStyle(.red) }
        }
        .font(BKFont.mono)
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
        BKTransportRow(
            isPlaying: model.isPlaying,
            actions: BKTransportActions(previousCut: { model.jumpCut(-1) },
                                        stepBack: { model.stepFrame(-1) },
                                        togglePlay: { model.togglePlay() },
                                        stepForward: { model.stepFrame(1) },
                                        nextCut: { model.jumpCut(1) }),
            leading: { if model.project.clips.isEmpty { infoLine } else { timeBadge } },
            trailing: { editHistoryControls }
        )
    }

    /// Undo, redo and full screen, at the right end of the transport row.
    private var editHistoryControls: some View {
        HStack(spacing: 0) {
            BKTransportButton(systemImage: "arrow.uturn.backward",
                              isEnabled: model.canUndo,
                              accessibilityLabel: tr("Undo", "되돌리기"),
                              action: model.undo)
            BKTransportButton(systemImage: "arrow.uturn.forward",
                              isEnabled: model.canRedo,
                              accessibilityLabel: tr("Redo", "다시 실행"),
                              action: model.redo)
            if !model.project.clips.isEmpty {
                BKTransportButton(systemImage: "arrow.up.left.and.arrow.down.right",
                                  accessibilityLabel: tr("Full screen", "전체 화면"),
                                  accessibilityID: "fullScreenButton",
                                  action: { showFullScreen = true })
            }
        }
    }

    /// The timeline with a + at the end of the picture track, and under it the rows for sound and text that are still empty.
    private var timelineArea: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                TimelineView(model: model, onDissolve: { dissolveSpot = $0 })
                    .overlay(alignment: .topLeading) { uiTestProbe }
                // the + that adds more videos to the project, at the end of the picture track (also on the empty rows below)
                Button { addFlow { showAddClips = true } } label: {
                    Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(.black)
                        .frame(width: 40, height: 40).background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                        .frame(width: 52, height: 44).contentShape(Rectangle())
                }
                .padding(.top, addTileTop)
                .accessibilityLabel(tr("Add videos", "영상 추가"))
                .accessibilityIdentifier("addVideosTile")
            }
        }
        .padding(.leading, 12)
        .padding(.bottom, 8)
        .onChange(of: model.showAlbumForEmpty) { _, kind in
            // the empty stretch's + has already let go of the selection (EditorModel.insertEmptySegment does it in the
            // same turn as the tap, before the picker is asked for); this only presents the picker
            switch kind {
            case .overlay: showAddOverlay = true
            case .audio: showAddVideoSound = true
            default: break
            }
            model.showAlbumForEmpty = nil
        }
        .background(GeometryReader { geo in Color.clear.onAppear { fitOnce(geo.size.width) } })
        // The tab already let go of the selection when it was pressed, so this menu never has a selected cut to offer
        // "detach its sound" for — that action lives in the clip row's More menu, where a cut really is selected.
        .confirmationDialog(tr("Audio", "오디오"), isPresented: $showAudioMenu, titleVisibility: .hidden) {
            Button(tr("Add music from Files…", "파일 앱에서 음악 추가…")) { addFlow { showMusicPicker = true } }
            Button(tr("Add sound of an album video…", "앨범 영상의 소리 추가…")) { addFlow { model.pendingEmptySeconds = nil; model.pendingEmptyStart = nil; showAddVideoSound = true } }
        }
    }

    @State private var showAudioMenu = false

    /// Where the + sits: level with the picture track (under the ruler and the helper rows the timeline keeps space for).
    private var addTileTop: CGFloat {
        TimelineView.rulerHeight + (model.selectedCutID != nil ? TimelineView.bowTieRowHeight + TimelineView.speedLaneHeight : 0)
            + CGFloat(model.laneCount(.overlay) + model.emptyRowCount(.overlay)) * TimelineView.overlayLaneHeight + 6 + (TimelineView.stripHeight - 40) / 2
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
        model.fit(width: width - 64)
    }

    /// Two levels. The main row is what a first-time editor needs (Split, Delete, Text, Music) with the rest behind More;
    /// a selected piece has its own row with a back arrow (Split, Join, Transition, Speed/Volume, Delete, …).
    private var toolbar: some View {
        let empty = model.project.cuts.isEmpty
        // the two rare clip tools share one menu, so the clip row keeps its spacing
        let canOverlay = model.selectedCutID != nil && model.project.cuts.filter { !$0.isDeleted }.count >= 2
        let canDetach = model.selectedCutID != nil && model.targetCut?.isMuted != true
        // every item gets the same share of the width, so the gaps between the items are equal
        return BKToolRow {
                if clipTools {
                    BKBackTool { leaveClipTools() }
                    BKToolRowDivider()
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
                        // the dissolve into the next cut: the same sheet the bow tie above the strip opens
                        tool("square.righthalf.filled", tr("Transition", "전환"), disabled: targetDissolveSpot == nil) { dissolveSpot = targetDissolveSpot }
                        // how the clip's picture sits in the frame: fit or fill, turn, mirror, crop
                        tool("crop.rotate", tr("Picture", "화면"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true) { showPicture = true }
                        // Speed, volume and mute live in their own sheet (labelled Clip for the tests and VoiceOver)
                        tool("gauge.with.needle", tr("Speed/Volume", "속도·볼륨"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true, label: tr("Clip", "클립")) { showAdjust = true }
                        tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                             model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil) { model.toggleDeleteOfTarget() }
                        // the rare ones: undo a split, send the cut to an overlay lane, or pull its sound out as its own layer
                        Group {
                            Menu {
                                Button { model.joinAtPlayhead() } label: { Label(tr("Join", "합치기"), systemImage: "arrow.triangle.merge") }
                                    .disabled(!model.canJoinAtPlayhead)
                                if canOverlay {
                                    Button { model.moveTargetCutToOverlay() } label: { Label(tr("To overlay", "오버레이로"), systemImage: "arrow.up.square") }
                                }
                                if canDetach {
                                    Button { model.detachTargetCutSound() } label: { Label(tr("Detach sound", "소리 분리"), systemImage: "speaker.wave.2.circle") }
                                }
                            } label: {
                                VStack(spacing: BKSpacing.xs + 1) {
                                    Image(systemName: "ellipsis").font(.system(size: 20))
                                    Text(tr("More", "더 보기")).font(BKFont.micro).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity).frame(height: BKLayout.tool)
                            }
                            .tint(.white)
                            .accessibilityLabel(tr("More clip tools", "컷 도구 더 보기"))
                            .accessibilityIdentifier("cutMoreMenu")
                        }
                    }
                } else {
                    // the cut under the playhead: split it, or delete it (it stays in place, dimmed) and bring it back
                    tool("scissors", tr("Split", "분할"), disabled: empty) { model.split() }
                    tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                         model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil) { model.toggleDeleteOfTarget() }
                    // Text goes in at the playhead and takes the selection (EditorModel.insertSubtitle); the old piece is let go first.
                    tool("textformat", tr("Text", "텍스트"), disabled: empty) { addFlow { _ = model.addSubtitle() } }
                    tool("music.note", tr("Music", "음악"), disabled: empty) { addFlow { showAudioMenu = true } }
                    // The rest: overlays, empty space, a subtitle file.
                    Menu {
                        // A menu cannot be hooked on open, so each item that leads to an add screen is a flow of its own.
                        Section {
                            Button { addFlow { showGapSheet = true } } label: { Label(tr("Add empty space", "빈 구간 추가"), systemImage: "rectangle.dashed") }
                            Button { addFlow { showSRTImport = true } } label: { Label(tr("Import subtitles (.srt)…", "자막 가져오기 (.srt)…"), systemImage: "doc.text") }
                        }
                        Section {
                            Button { addFlow { model.pendingEmptySeconds = nil; model.pendingEmptyStart = nil; showAddOverlay = true } } label: { Label(tr("Add overlay video…", "오버레이 영상 추가…"), systemImage: "rectangle.on.rectangle") }
                            Button { addFlow { showImagePicker = true } } label: { Label(tr("Add picture from Photos…", "앨범 사진 추가…"), systemImage: "photo") }
                            Button { addFlow { showImageFiles = true } } label: { Label(tr("Add picture from Files…", "파일 앱 이미지 추가…"), systemImage: "doc.richtext") }
                        }
                    } label: { toolLabel("ellipsis", tr("More", "더 보기")) }
                        .tint(.white).disabled(empty).opacity(empty ? BKColor.disabled : 1)
                        // the top bar has a More of its own (projects, settings): this one says what it holds
                        .accessibilityLabel(tr("More tools", "도구 더 보기"))
                        .accessibilityIdentifier("insertMenu")
                }
            }
        // Frame stepping (VoiceOver adjusts the timeline by one frame) and fit-to-width have no buttons any more.
        .accessibilityAction(named: tr("Fit timeline", "타임라인 맞춤")) { model.fit(width: max(viewportWidth - 64, 100)) }
    }

    /// Every way into an add flow goes through here — a tab that opens a menu, a + that opens a picker, a sheet — so the
    /// order is the same everywhere: the selected piece is let go **first**, then the screen appears. One wrapper instead
    /// of a `clearSelection()` per call site, because a missing call is invisible until someone sees another segment's
    /// tool row behind a picker. (The empty stretch's + is the one flow that starts in the model: `insertEmptySegment`
    /// clears there, in the same turn as the tap, before it asks for the picker.)
    private func addFlow(_ present: () -> Void) {
        model.clearSelection()
        present()
    }

    /// The bundled samples: into Photos (once), then joined here like videos picked in the album.
    private func trySamples() {
        addingSamples = true
        Task {
            defer { addingSamples = false }
            if !library.hasAccess { await library.requestAccess() }
            guard library.hasAccess else {
                // denied (now or before): the tap must not end in silence
                model.errorMessage = tr("Allow photo access in Settings to try the sample videos.",
                                        "설정에서 사진 접근을 허용하면 샘플 영상을 써 볼 수 있습니다.")
                return
            }
            do {
                let assets = try await SampleVideos.assets(library: library)
                await model.insertClips(assets, atPlayhead: true)
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    /// The boundary after the selected cut, when a dissolve can sit there.
    private var targetDissolveSpot: EditorModel.DissolveSpot? {
        guard let id = model.targetCut?.id else { return nil }
        return model.dissolveSpots.first { $0.cutID == id }
    }

    private func leaveClipTools() {
        model.clearSelection()
    }

    private func toolLabel(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: BKSpacing.xs + 1) {
            Image(systemName: symbol).font(.system(size: 20))
            Text(title).font(BKFont.micro).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).frame(height: BKLayout.tool)
    }

    private func tool(_ symbol: String, _ title: String, disabled: Bool, label: String? = nil, action: @escaping () -> Void) -> some View {
        BKToolItem(systemImage: symbol, title: title, isEnabled: !disabled, spokenTitle: label, action: action)
    }
}

private extension View {
    /// The preview's accessibility: one element named "preview" that pages with Next/Previous video, but only while
    /// it shows a video. Empty, it is left alone so the buttons inside stay separate elements with their own ids.
    @ViewBuilder
    func previewAccessibility(_ showsVideo: Bool, next: @escaping () -> Void, previous: @escaping () -> Void) -> some View {
        if showsVideo {
            self
                .accessibilityAction(named: tr("Next video", "다음 영상"), next)
                .accessibilityAction(named: tr("Previous video", "이전 영상"), previous)
                .accessibilityIdentifier("preview")
        } else {
            self
        }
    }
}
