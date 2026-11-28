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
    /// The last edited projects, shown on the empty first screen under the + (open one with a tap).
    var recentProjects: [EditProject] = []
    var onOpenProject: ((EditProject) -> Void)? = nil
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
    @State private var showTimelapse = false
    @State private var logShareURL: URL?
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
    /// The subtitle list (every line, edited one by one) and FINALiER's split popup.
    @State private var showSubtitleList = false
    @State private var subtitleSplit: SubtitleSplitRequest?
    @State private var subtitleTime: SubtitleTimeRequest?
    struct SubtitleSplitRequest: Identifiable { let id = UUID(); let text: String; let at: Double; let start: Double; let end: Double }
    /// Which half of the subtitle sheet opens: the words, or the look.
    @State private var subtitleSheetPart: SubtitleSheet.Part = .text
    @State private var showSRTImport = false
    @State private var dissolveSpot: EditorModel.DissolveSpot?
    @State private var confirmRevert = false
    /// The guide (how to use the app), from the start screen, the More menu and the hint bar.
    @State private var showHelp = false
    @State private var viewportWidth: CGFloat = 0
    @State private var pageOffset: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.loadState {
            case .loading:
                VStack(spacing: 20) {
                    ProgressView(tr("Loading video…", "영상을 불러오는 중…"))
                    if let p = model.loadProgress, let detail = Self.progressDetail(p) {
                        Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).accessibilityIdentifier("loadProgress")
                    }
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
        .onReceive(NotificationCenter.default.publisher(for: .bokkiWillSwitchLanguage)) { _ in model.autosaveNow() }
        .confirmationDialog(tr("Revert to the original cuts?", "원본 상태로 되돌릴까요?"), isPresented: $confirmRevert, titleVisibility: .visible) {
            Button(tr("Revert", "되돌리기"), role: .destructive) { model.revertToOriginal() }
            Button(tr("Keep edits", "편집 유지"), role: .cancel) {}
        } message: { Text(tr("Every video goes back to its full length. Undo brings the edits back.", "모든 영상이 원래 길이로 돌아갑니다. 되돌리기로 편집을 다시 불러올 수 있습니다.")) }
        .confirmationDialog(tr("Some subtitles are already there", "겹치는 자막이 있습니다"),
                            isPresented: Binding(get: { model.pendingSRT != nil }, set: { if !$0 { model.pendingSRT = nil } }),
                            titleVisibility: .visible, presenting: model.pendingSRT) { pending in
            Button(tr("Replace them with the file's", "파일 자막으로 바꾸기")) { model.finishSRTImport(pending.text, overlap: .replaceExisting) }
            Button(tr("Keep them, skip the file's", "기존 자막 유지 (겹치는 것 건너뛰기)")) { model.finishSRTImport(pending.text, overlap: .keepExisting) }
            Button(tr("Cancel", "취소"), role: .cancel) { model.pendingSRT = nil }
        } message: { pending in
            Text(tr("\(pending.overlaps) subtitles on the timeline overlap the file's.", "타임라인의 자막 \(pending.overlaps)개가 파일의 자막과 겹칩니다."))
        }
        .confirmationDialog(tr("Discard changes?", "변경 사항을 버릴까요?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(tr("Discard Changes", "변경 사항 버리기"), role: .destructive, action: onClose)
            Button(tr("Keep Editing", "계속 편집"), role: .cancel) {}
        }
        .alert(tr("Couldn't add videos", "영상을 추가하지 못했습니다"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .alert(tr("The timelapse couldn't be made", "타임랩스를 만들지 못했습니다"), isPresented: Binding(get: { model.timelapseFailure != nil }, set: { if !$0 { model.timelapseFailure = nil } })) {
            Button(tr("Try again", "다시 시도")) { model.retryTimelapses() }
            Button(tr("Send the log", "로그 보내기")) {
                model.timelapseFailure = nil
                // after the alert has gone: a sheet asked for while it is still closing is not shown
                Task { @MainActor in try? await Task.sleep(nanoseconds: 450_000_000); logShareURL = AppLog.makeShareFile() }
            }
            Button(tr("Close", "닫기"), role: .cancel) {}
        } message: {
            Text((model.timelapseFailure ?? "") + tr("\n\nUntil it is made, the preview plays the original footage.", "\n\n만들어질 때까지 미리보기는 원본 영상으로 재생됩니다."))
        }
        .logShareSheet($logShareURL)
        .sheet(isPresented: $showAddClips) {
            let exclude = Set(model.project.clips.map(\.assetIdentifier))
            let add: ([PHAsset]) -> Void = { assets in model.startAdding(assets, atPlayhead: true) }
            if let picker {
                picker(exclude, add, { showAddClips = false })
            } else {
                AddClipsSheet(library: library, exclude: exclude, onAdd: add)
            }
        }
        .sheet(item: $dissolveSpot) { spot in
            DissolveSheet(current: spot.active, style: spot.style) { style, seconds, everywhere in
                model.setTransition(style, seconds: seconds, afterCutID: spot.cutID, everywhere: everywhere)
            }
            .bkSheetHeight(330)
            .presentationBackgroundInteraction(.enabled(upThrough: .height(330)))
            .presentationBackground(Color(white: 0.11))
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
                SubtitleSheet(part: subtitleSheetPart, text: subtitle.text, style: model.subtitleStyle(for: subtitle), apply: { text, style in model.applySubtitle(text: text, style: style) },
                              saveDefault: { model.saveSubtitleDefault($0) },
                              cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) },
                              splitAt: { at in let id = subtitle.id; DispatchQueue.main.async { model.splitSubtitleAtCursor(id: id, textAt: at) } })
                    .onAppear { model.beginSheetEdit() }
                    // small, so the preview stays in view above it; with the style sheet open the subtitle can still be
                    // dragged and pinched on the preview
                    .bkSheetHeight(subtitleSheetPart == .text ? 170 : 330)
                    .presentationBackgroundInteraction(.enabled(upThrough: .height(330)))
            }
        }
        .sheet(isPresented: $showSubtitleList, onDismiss: { model.endSheetEdit(keep: true) }) {
            SubtitleListSheet(model: model,
                              onAdd: { _ = model.addSubtitle() },
                              onImportSRT: { showSubtitleList = false; showSRTImport = true },
                              onClose: { showSubtitleList = false })
                .onAppear { model.beginSheetEdit() }
                // low enough that the preview and the playhead stay in view; tapping a line moves the playhead there
                .presentationDetents([.fraction(0.45), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))
        }
        .sheet(item: $subtitleTime) { request in
            SubtitleTimeSheet(request: request, playhead: model.time.seconds,
                              onApply: { start, end, push in model.setSubtitleTime(id: request.id, start: start, end: end, push: push); subtitleTime = nil },
                              onCancel: { subtitleTime = nil })
                .bkSheetHeight(360)
        }
        .sheet(item: $subtitleSplit) { request in
            SubtitleSplitSheet(text: request.text, at: request.at, start: request.start, end: request.end,
                               onSplit: { cut in model.splitSelectedSubtitle(at: CMTime(seconds: request.at, preferredTimescale: 600), textAt: cut); subtitleSplit = nil },
                               onCancel: { subtitleSplit = nil })
                .bkSheetHeight(300)
        }
        .onChange(of: model.propertiesRequest) { _, kind in
            guard let kind else { return }
            switch kind { case .subtitle: subtitleSheetPart = .text; showSubtitleSheet = true; case .audio: showAudioSheet = true; case .overlay: showOverlaySheet = true }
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
                    .bkSheetHeight(330)
            }
        }
        .sheet(isPresented: $showOverlaySheet, onDismiss: { model.endSheetEdit(keep: true); leaveClipTools() }) {
            if let overlay = model.selectedOverlay {
                OverlaySheet(overlay: overlay, apply: { style, muted, volume in model.applyOverlaySettings(style, muted: muted, volume: volume) },
                             cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .bkSheetHeight(460)
            }
        }
        .sheet(isPresented: $showGapSheet) {
            GapSheet { seconds in model.addGap(seconds: seconds) }
                .bkSheetHeight(250)
        }
        .sheet(isPresented: $showTimelapse, onDismiss: { leaveClipTools() }) {
            if let cut = model.targetCut {
                TimelapsePanel(cut: cut, sourceFPS: model.frameRate(of: cut.clipID),
                               isLossless: { model.timelapseIsLossless($0, for: cut) },
                               apply: { model.applyTimelapse($0) })
                    .bkSheetHeight(380)
            }
        }
        .sheet(isPresented: $showAdjust, onDismiss: { model.endSheetEdit(keep: true); leaveClipTools() }) {
            // the clip panel sits low, like the editors' bottom panel: the preview stays in view and keeps playing changes
            if let cut = model.targetCut, let run = model.project.speedGroupRange(ofCut: cut.id) {
                ClipPanel(cut: cut, curve: model.targetSpeedCurve,
                          fadeIn: model.project.cuts[run.lowerBound].fadeIn, fadeOut: model.project.cuts[run.upperBound].fadeOut,
                          apply: { speed, curve, volume, muted, fadeIn, fadeOut in
                              model.adjustTarget(speed: speed, curve: curve, volume: volume, muted: muted, fadeIn: fadeIn, fadeOut: fadeOut)
                          },
                          cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .bkSheetHeight(400)
                    .presentationBackgroundInteraction(.enabled(upThrough: .height(400)))
                    .presentationBackground(Color(white: 0.11))
            }
        }
        .sheet(isPresented: $showHelp) { HelpView(onClose: { showHelp = false }) }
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
            if model.project.clips.isEmpty {
                // nothing to edit yet: the start screen (docs/UX-MODEL.md), not the editor's empty bars and rows
                startTopBar
                StartScreen(library: library, recentProjects: recentProjects, addingSamples: addingSamples,
                            onChoose: { addFlow { showAddClips = true } },
                            onSamples: { addFlow { trySamples() } },
                            onOpenProject: onOpenProject, onProjects: onProjects,
                            onHelp: { showHelp = true })
                    .overlay { ZStack { statusOverlays } }
                    .overlay(alignment: .topLeading) { uiTestProbe }
                    .animation(.easeInOut(duration: 0.2), value: model.toast)
            } else {
                topBar
                preview
                controlsRow
                ClipStrip(model: model, onAdd: nil)
                timelineArea
                if settings.showHints { hintBar }
                toolbar
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    /// The start screen's bar: only the way to the projects, the settings and the guide. Close and Export come with the first video.
    private var startTopBar: some View {
        HStack(spacing: BKSpacing.sm) {
            Spacer()
            Menu {
                if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                Button { showHelp = true } label: { Label(tr("How to use", "사용법"), systemImage: "questionmark.circle") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18, weight: .medium))
                    .frame(width: BKHit.icon, height: BKHit.icon)
            }
            .tint(.white)
            .accessibilityLabel(tr("More", "더 보기"))
        }
        .padding(.horizontal, BKSpacing.sm)
        .frame(height: BKLayout.topBar)
    }

    /// One sentence about what can be done right now, above the tools; a tap opens the guide.
    private var hintBar: some View {
        let hint = EditorGuide.hint(for: model, mediaMenu: mediaMenu)
        return BKHintBar(symbol: hint.symbol, text: hint.text, stateID: hint.id, accessibilityID: "editorHint") { showHelp = true }
            .animation(BKMotion.quick, value: hint.id)
    }

    /// Laid over the picture, or over the start screen while the first videos come in: the adding card and the toast.
    @ViewBuilder private var statusOverlays: some View {
        if let p = model.addProgress {
            BKProgressCard(title: tr("Adding videos \(min(p.done + 1, p.total))/\(p.total)", "영상 넣는 중 \(min(p.done + 1, p.total))/\(p.total)"),
                           detail: Self.progressDetail(p), cancelTitle: tr("Cancel", "취소"),
                           onCancel: { model.cancelAdding() }, accessibilityID: "addProgress")
        }
        if let p = model.timelapseProgress {
            BKProgressCard(title: String(format: tr("Making the timelapse %d%%", "타임랩스 만드는 중 %d%%"), Int(p * 100)),
                           detail: tr("You can keep editing.", "편집은 계속할 수 있습니다."), cancelTitle: tr("Stop", "멈추기"),
                           onCancel: { model.stopMakingTimelapses() }, accessibilityID: "timelapseProgress")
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
                Button { showHelp = true } label: { Label(tr("How to use", "사용법"), systemImage: "questionmark.circle") }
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
        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
        .accessibilityIdentifier("videoInfo")
    }

    /// The preview pages by swipe: between the videos of a project, or through the album for a single video.
    private var pagesBySwipe: Bool { (model.clipOrder.count > 1 || onAlbumStep != nil) && model.selectedLayer == nil }

    @State private var showFullScreen = false

    private var preview: some View {
        ZStack {
            Color.black
            PlayerView(player: model.player)
                .modifier(PictureTwoFingerGesture(model: model))
            SubtitleOverlay(model: model)
            OverlayHandles(model: model)
            PictureCropOverlay(model: model)
        }
        .overlay(alignment: .trailing) { VolumeBar(volume: deviceVolume, muted: $model.isMuted).padding(.trailing, 8) }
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
        .previewAccessibility(true, next: { _ = model.stepClip(1) }, previous: { _ = model.stepClip(-1) })
        // after the preview's accessibility: the toast and the progress card stay their own elements (a container id would fold them in)
        .overlay { ZStack { statusOverlays } }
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
        .lineLimit(1).minimumScaleFactor(0.6)
        .accessibilityLabel(formatTime(model.time))
        .accessibilityIdentifier("timeBadge")
    }

    /// mm:ss, as a phone editor shows the playhead (the frame-exact time is the badge's accessibility label).
    static func clock(_ t: CMTime) -> String {
        let s = max(Int(t.seconds.rounded(.down)), 0)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// Under the preview: the time on the left, the transport in the middle (« ‹ ▶ › »: previous / next cut, one frame back /
    /// forward, play), full screen on the right.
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

    /// Full screen, at the right end of the transport row (undo and redo are at the end of the tool row).
    private var editHistoryControls: some View {
        HStack(spacing: 0) {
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
                    .overlay(alignment: .topLeading) {
                        // while the end of the film is on screen, the + rides right behind the last cut (owner, after build 85)
                        if let x = endPlusX { addVideosButton.offset(x: x, y: addTileTop) }
                    }
                // the + that adds more videos to the project, at the end of the picture track: only while the end of
                // the film is off screen, so there is one + at a time. It keeps its place so the timeline width stays put.
                addVideosButton
                    .padding(.top, addTileTop)
                    .opacity(endPlusX == nil ? 1 : 0)
                    .allowsHitTesting(endPlusX == nil)
                    .accessibilityHidden(endPlusX != nil)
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
    /// The media submenu of the main row (videos, photo, image file, empty space), VLLO-style.
    @State private var mediaMenu = false

    /// The + that adds videos. Both places use it, and only one of them shows at a time, so they share the identifier.
    private var addVideosButton: some View {
        Button { addFlow { showAddClips = true } } label: {
            Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(.black)
                .frame(width: 40, height: 40).background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                .frame(width: 52, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(tr("Add videos", "영상 추가"))
        .accessibilityIdentifier("addVideosTile")
    }

    /// Left edge of the + behind the last cut, in timeline points, or nil while the end of the film is off screen.
    private var endPlusX: Double? {
        guard !model.project.cuts.isEmpty, model.viewportWidth > 0 else { return nil }
        let x = model.geometry.x(forSeconds: model.project.timelineDuration.seconds) + 2
        return x >= 0 && x + 52 <= model.viewportWidth ? x : nil
    }

    /// Where the + sits: level with the picture track (under the ruler and the helper rows the timeline keeps space for).
    private var addTileTop: CGFloat {
        TimelineView.rulerHeight + (model.selectedCutID != nil ? TimelineView.bowTieRowHeight + TimelineView.speedLaneHeight : 0)
            + CGFloat(model.laneCount(.overlay) + model.emptyRowCount(.overlay)) * TimelineView.overlayLaneHeight + 6 + (TimelineView.stripHeight - 40) / 2
    }

    /// Exposes exact numbers to XCUITest (only with `-ui-test`); invisible and ignored otherwise.
    @ViewBuilder private var uiTestProbe: some View {
        if CommandLine.arguments.contains("-ui-test") { UITestProbe(model: model) }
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
        // the rare clip tools only show when they can do something
        let canOverlay = model.selectedCutID != nil && model.project.cuts.filter { !$0.isDeleted }.count >= 2
        let canDetach = model.selectedCutID != nil && model.targetCut?.isMuted != true
        // the tools scroll sideways (no More menus); the way back and undo / redo stay put at the ends
        return BKScrollingToolRow {
            if clipTools || mediaMenu {
                BKBackTool { if clipTools { leaveClipTools() } else { mediaMenu = false } }.frame(width: 40)
                BKToolRowDivider()
            }
        } tools: {
            if clipTools {
                // a selected subtitle, sound or overlay gets a row of its own kind: edit it, split it at the playhead,
                // add another of the same kind (for subtitles also from an SRT file), delete it
                if model.selectedSubtitleID != nil {
                    tool("character.cursor.ibeam", tr("Text", "텍스트"), disabled: false, label: tr("Subtitle", "자막")) { subtitleSheetPart = .text; showSubtitleSheet = true }
                    tool("paintbrush", tr("Style", "스타일"), disabled: false, label: tr("Subtitle style", "자막 스타일"), id: "subtitleStyleTool") { subtitleSheetPart = .style; showSubtitleSheet = true }
                    tool("clock", tr("Time", "시간"), disabled: false, label: tr("Subtitle time", "자막 시간"), id: "subtitleTimeTool") { openSubtitleTime() }
                    tool("scissors", tr("Split", "분할"), disabled: model.subtitleSplitTime() == nil, why: EditorGuide.Why.subtitleTooShort) { openSubtitleSplit() }
                    tool("list.bullet.rectangle", tr("List", "목록"), disabled: false, label: tr("Subtitle list", "자막 목록"), id: "subtitleListTool") { showSubtitleList = true }
                    tool("plus.bubble", tr("New", "새 자막"), disabled: false, label: tr("New subtitle", "새 자막"), id: "newSubtitleTool") { addFlow { _ = model.addSubtitle() } }
                    tool("captions.bubble", tr("Subtitle file", "자막 파일"), disabled: false, label: tr("Import SRT subtitles", "SRT 자막 불러오기"), id: "importSRTTool") { addFlow { showSRTImport = true } }
                    tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedSubtitle() }
                } else if model.selectedAudioID != nil {
                    tool("slider.horizontal.3", tr("Volume·Fade", "볼륨·페이드"), disabled: false, label: tr("Sound", "소리")) { showAudioSheet = true }
                    tool("scissors", tr("Split", "분할"), disabled: false) { model.split() }
                    tool("music.note", tr("Add music", "음악 추가"), disabled: false, id: "addMusicTool") { addFlow { showAudioMenu = true } }
                    tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedAudio() }
                } else if model.selectedOverlayID != nil {
                    tool("slider.horizontal.3", tr("Overlay", "오버레이"), disabled: false) { showOverlaySheet = true }
                    tool("scissors", tr("Split", "분할"), disabled: false) { model.split() }
                    tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedOverlay() }
                } else if model.selectedGapCutID != nil {
                    tool("trash", tr("Delete", "삭제"), disabled: false) { model.removeSelectedGap() }
                } else {
                    // the most used first; the rare ones (join, to overlay, detach sound) are further along the row
                    tool("scissors", tr("Split", "분할"), disabled: false) { model.split() }
                    // Speed, volume and mute live in their own sheet (labelled Clip for the tests and VoiceOver)
                    tool("gauge.with.needle", tr("Speed/Volume", "속도·볼륨"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true || model.targetCut?.timelapse != nil,
                         why: model.targetCut?.timelapse != nil ? tr("A timelapse has its own speed: change it in Timelapse.", "타임랩스 컷의 속도는 타임랩스에서 바꿉니다.") : offReason,
                         label: tr("Clip", "클립")) { showAdjust = true }
                    tool("timelapse", tr("Timelapse", "타임랩스"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true,
                         why: offReason, id: "timelapseTool") { showTimelapse = true }
                    tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                         model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil,
                         why: EditorGuide.Why.noCutHere) { model.toggleDeleteOfTarget() }
                    // the dissolve into the next cut: the same sheet the bow tie above the strip opens
                    tool("square.righthalf.filled", tr("Transition", "전환"), disabled: targetDissolveSpot == nil,
                         why: model.targetCut?.isDeleted == true ? EditorGuide.Why.deletedPiece : EditorGuide.Why.noNextPiece) { dissolveSpot = targetDissolveSpot }
                    // crop, turn, mirror, fit/fill on the preview itself (two fingers there turn and zoom the picture)
                    tool("crop.rotate", tr("Crop", "자르기"), disabled: model.targetCut == nil || model.targetCut?.isDeleted == true, why: offReason, id: "cropTool") { model.beginCrop() }
                    tool("arrow.triangle.merge", tr("Join", "합치기"), disabled: !model.canJoinAtPlayhead, why: EditorGuide.Why.notOnASplit) { model.joinAtPlayhead() }
                    if canOverlay {
                        tool("arrow.up.square", tr("To overlay", "오버레이로"), disabled: false) { model.moveTargetCutToOverlay() }
                    }
                    if canDetach {
                        tool("speaker.wave.2.circle", tr("Detach sound", "소리 분리"), disabled: false) { model.detachTargetCutSound() }
                    }
                }
            } else if mediaMenu {
                // VLLO's media tab: everything that goes onto the picture track
                tool("video.badge.plus", tr("Videos", "영상"), disabled: false, label: tr("Add videos", "영상 추가"), id: "mediaAddVideos") { mediaMenu = false; addFlow { showAddClips = true } }
                tool("photo", tr("Photo", "사진"), disabled: empty) { mediaMenu = false; addFlow { showImagePicker = true } }
                tool("doc.richtext", tr("Image file", "이미지 파일"), disabled: empty, label: tr("Add picture from Files", "파일 앱 이미지 추가")) { mediaMenu = false; addFlow { showImageFiles = true } }
                tool("rectangle.dashed", tr("Empty", "빈 구간"), disabled: empty, label: tr("Add empty space", "빈 구간 추가")) { mediaMenu = false; addFlow { showGapSheet = true } }
            } else {
                // VLLO's order, cut editing first: split and delete act on the cut under the playhead (a deleted cut
                // stays in place, hatched, and comes back with Restore), then media, music, subtitles and overlay
                tool("scissors", tr("Split", "분할"), disabled: empty) { model.split() }
                tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                     model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil,
                     why: EditorGuide.Why.noCutHere) { model.toggleDeleteOfTarget() }
                tool("photo.on.rectangle", tr("Media", "미디어"), disabled: false, id: "mediaTool") { model.clearSelection(); mediaMenu = true }
                tool("music.note", tr("Music", "음악"), disabled: empty) { addFlow { showAudioMenu = true } }
                // Text goes in at the playhead and takes the selection (EditorModel.insertSubtitle); the old piece is let go first.
                tool("textformat", tr("Text", "자막"), disabled: empty, label: tr("Text", "자막 추가")) { addFlow { _ = model.addSubtitle() } }
                tool("captions.bubble", tr("Subtitle file", "자막 파일"), disabled: empty, label: tr("Import subtitles", "자막 가져오기")) { addFlow { showSRTImport = true } }
                if !model.project.subtitleList.isEmpty {
                    tool("list.bullet.rectangle", tr("Subtitles", "자막 목록"), disabled: false, label: tr("Subtitle list", "자막 목록"), id: "subtitleListMainTool") { showSubtitleList = true }
                }
                tool("rectangle.on.rectangle", tr("Overlay", "오버레이"), disabled: empty, id: "addOverlayTool") {
                    addFlow { model.pendingEmptySeconds = nil; model.pendingEmptyStart = nil; showAddOverlay = true }
                }
            }
        } trailing: {
            BKToolRowDivider()
            // undo and redo never scroll away: the same place on every row
            BKToolItem(systemImage: "arrow.uturn.backward", title: tr("Undo", "되돌리기"), isEnabled: model.canUndo,
                       onDisabledTap: { model.flash(EditorGuide.Why.nothingToUndo) }, action: model.undo).frame(width: 50)
            BKToolItem(systemImage: "arrow.uturn.forward", title: tr("Redo", "다시 실행"), isEnabled: model.canRedo,
                       onDisabledTap: { model.flash(EditorGuide.Why.nothingToRedo) }, action: model.redo).frame(width: 50)
        }
        // Frame stepping (VoiceOver adjusts the timeline by one frame) and fit-to-width have no buttons any more.
        .accessibilityAction(named: tr("Fit timeline", "타임라인 맞춤")) { model.fit(width: max(viewportWidth - 64, 100)) }
        // picking a piece on the timeline leaves the media submenu behind: back from the piece is the main row
        .onChange(of: clipTools) { _, on in if on { mediaMenu = false } }
    }

    /// FINALiER's split for the selected subtitle: the popup proposes where its words are cut.
    /// "Downloading from iCloud 40%" while a video comes down; nil when it is already on the device.
    static func progressDetail(_ p: EditorModel.AddProgress) -> String? {
        guard let f = p.download, f < 1 else { return p.total > 1 ? tr("Video \(min(p.done + 1, p.total)) of \(p.total)", "\(p.total)개 중 \(min(p.done + 1, p.total))번째") : nil }
        let percent = Int((f * 100).rounded())
        return tr("Downloading from iCloud \(percent)%", "iCloud에서 내려받는 중 \(percent)%")
    }

    private func openSubtitleTime() {
        guard let id = model.selectedSubtitleID, let line = model.project.resolvedSubtitles().first(where: { $0.id == id }) else { return }
        if model.isPlaying { model.pause() }
        subtitleTime = SubtitleTimeRequest(id: id, start: line.start.seconds, end: line.end.seconds)
    }

    private func openSubtitleSplit() {
        guard let at = model.subtitleSplitTime(), let id = model.selectedSubtitleID,
              let line = model.project.resolvedSubtitles().first(where: { $0.id == id }) else { return }
        subtitleSplit = SubtitleSplitRequest(text: line.segment.text, at: at.seconds, start: line.start.seconds, end: line.end.seconds)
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
                model.startAdding(assets, atPlayhead: true)
                await model.addTask?.value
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

    /// Why the clip tools that need a kept piece (speed, crop) are off.
    private var offReason: String {
        model.targetCut?.isDeleted == true ? EditorGuide.Why.deletedPiece : EditorGuide.Why.noCutHere
    }

    /// `why` is said in a toast when the tool is tapped while it is off (EditorGuide.Why).
    private func tool(_ symbol: String, _ title: String, disabled: Bool, why: String? = nil, label: String? = nil, id: String? = nil, action: @escaping () -> Void) -> some View {
        BKToolItem(systemImage: symbol, title: title, isEnabled: !disabled, spokenTitle: label, accessibilityID: id,
                   onDisabledTap: why.map { text in { model.flash(text) } }, action: action)
            .frame(width: BKLayout.scrollTool)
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

/// The `cutlist` probe in a view of its own: it reads `uiTestState`, which changes with every touch in UI tests (the
/// touch log). Read in `EditorView`'s body, that redrew the whole editor on every touch, the More menu with it, and a menu
/// item tapped by XCUITest lost its action while the menu was rebuilt under the finger (`testSaveCurrentFrameShowsConfirmation`).
private struct UITestProbe: View {
    let model: EditorModel
    var body: some View {
        Color.clear.frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("cutlist")
            .accessibilityLabel(model.uiTestState)
    }
}
