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
    var picker: ((_ exclude: Set<String>, _ purpose: PickPurpose, _ add: @escaping ([PHAsset]) -> Void, _ close: @escaping () -> Void) -> AnyView)? = nil
    let onClose: () -> Void

    @State private var confirmDiscard = false
    @State private var deviceVolume = DeviceVolume()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    /// Which sheet, file picker and submenu is open (`EditorSheet`); `-home` opens the album straight away (screenshots).
    @State private var ui = EditorUI(sheet: CommandLine.arguments.contains("-home") ? .addClips : nil)
    /// Adding the bundled sample videos (they go into Photos first, which takes a moment).
    @State private var addingSamples = false
    @State private var logShareURL: URL?
    @State private var pickedImage: PhotosPickerItem?
    @State private var confirmRevert = false
    /// The name being typed in "Rename project…" (nil: the alert is closed).
    @State private var renameText = ""
    @State private var showRename = false
    @State private var viewportWidth: CGFloat = 0
    @State private var pageOffset: CGFloat = 0
    /// The window's size class and size pick the arrangement (`EditorArrangement`): a narrow window is the phone layout.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.undoManager) private var undoManager
    @State private var windowSize: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.loadState {
            case .loading:
                // the first thing seen after choosing a video: the same quiet card as every other wait, with a line that
                // says what is (not) happening to the original
                VStack(spacing: BKSpacing.md) {
                    ProgressView().controlSize(.large).tint(.white)
                    Text(tr("Loading video…", "영상을 불러오는 중…")).font(.body.weight(.semibold)).foregroundStyle(.white)
                    if let p = model.loadProgress, let detail = Self.progressDetail(p) {
                        Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(.white.opacity(0.7)).accessibilityIdentifier("loadProgress")
                    }
                    Text(tr("Your original stays as it is.", "원본은 그대로 둡니다."))
                        .font(.footnote).foregroundStyle(.white.opacity(0.55))
                    Button(tr("Cancel", "취소"), action: onClose).buttonStyle(.bordered).controlSize(.large).tint(.white)
                        .padding(.top, BKSpacing.sm)
                }
                .padding(.horizontal, 32)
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
        // the keyboard of the subtitle sheet must not squeeze the editor: the preview (the only flexible part) shrank to
        // nothing and the words being typed could not be seen on the picture (2026-12-02); the sheet covers the lower rows instead
        .ignoresSafeArea(.keyboard)
        .preferredColorScheme(.dark)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        .environment(\.bkMetrics, arrangement == .phone ? .compact : .regular)
        // the hardware keyboard's shortcuts (EditorCommands, listed when ⌘ is held)
        .focusedSceneValue(\.editorKeys, keyActions)
        // the keys without ⌘ (Space, the arrows, Delete, Esc): see EditorKeyCatcher
        .background(EditorKeyCatcher(active: !isTyping && !isCovered, actions: keyActions).frame(width: 1, height: 1))
        .onChange(of: ui.sheet?.id) { _, _ in
            // a panel has no dismiss animation to wait for: its closing work runs at once (a sheet's runs in onDismiss)
            if arrangement != .phone { sheetsClosed() }
        }
        .onChange(of: selectionKey) { _, _ in panelSelectionChanged() }
        .task {
            // the task runs again when the editor reappears (after a full-screen cover): the loaded project stays as it is
            guard model.loadState != .ready else { return }
            await model.load()
            let args = CommandLine.arguments
            if args.contains("-demo") { await model.runDemo() }
            if args.contains("-speed2") { model.applyDemoAdjustments() }
            // not on the empty editor that follows a close: the demo layers belong on the video the launch opened
            if args.contains(where: { $0 == "-layers" || $0.hasPrefix("-layers=") }), !model.project.cuts.isEmpty { await model.addDemoLayers(library: library) }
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
        // the alert closes (and `showRename` turns false) before the button's action runs: the typed name lives in its own state
        .alert(tr("Rename project", "프로젝트 이름 바꾸기"), isPresented: $showRename) {
            TextField(tr("Name", "이름"), text: $renameText)
            Button(tr("Cancel", "취소"), role: .cancel) {}
            Button(tr("Save", "저장")) {
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { model.rename(name) }
            }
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
        .sheet(item: systemSheet, onDismiss: sheetsClosed) { sheet in sheetContent(sheet) }
        .photosPicker(isPresented: $ui.showImagePicker, selection: $pickedImage, matching: .images)
        .onChange(of: pickedImage) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { await model.addImageOverlay(data: data, name: tr("Photo", "사진")) }
                pickedImage = nil
            }
        }
        .fileImporter(isPresented: Binding(get: { ui.filePick != nil }, set: { if !$0 { ui.filePick = nil } }),
                      allowedContentTypes: Self.contentTypes(for: ui.filePick ?? lastFilePick)) { result in
            let kind = ui.filePick ?? lastFilePick
            ui.filePick = nil
            guard case .success(let url) = result else { return }
            picked(url, as: kind)
        }
        .onChange(of: ui.filePick) { _, kind in if let kind { lastFilePick = kind } }
        .onChange(of: model.propertiesRequest) { _, kind in
            guard let kind else { return }
            switch kind { case .subtitle: ui.sheet = .subtitle(.text); case .audio: ui.sheet = .audio; case .overlay: ui.sheet = .overlay }
            model.propertiesRequest = nil
        }
        .sheet(isPresented: $model.showStartCanvas) { CanvasStartSheet(model: model) }
        .sheet(isPresented: $model.showOutputOptions) {
            OutputSheet(model: model) { model.showOutputOptions = false; Task { await model.requestExport() } }
        }
        .sheet(isPresented: Binding(get: { model.exportStage != .idle }, set: { if !$0 { model.cancelExport() } })) {
            ExportSheet(model: model).interactiveDismissDisabled(model.isExporting)
        }
        .analyticsScreen(.editor, back: .home)
    }

    /// The file picker's kind while it closes (the binding is already nil when the result arrives).
    @State private var lastFilePick: EditorFilePick = .image

    private static func contentTypes(for kind: EditorFilePick) -> [UTType] {
        switch kind {
        case .image: [.image]
        case .srt: [UTType(filenameExtension: "srt") ?? .plainText, .plainText]
        case .music, .soundEffect: [.audio]
        }
    }

    private func picked(_ url: URL, as kind: EditorFilePick) {
        switch kind {
        case .image:
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) { await model.addImageOverlay(data: data, name: url.deletingPathExtension().lastPathComponent) }
            }
        case .srt: model.importSRT(from: url)
        case .music: Task { await model.addMusic(from: url) }
        case .soundEffect: Task { await model.addMusic(from: url, kind: .effect) }
        }
    }

    /// The closing work of every sheet that has left the screen: a property sheet ends its undo step, and a sheet of the
    /// selected piece lets go of the selection.
    private func sheetsClosed() {
        let closed = ui.closing
        ui.closing = []
        for sheet in closed {
            if sheet.isPropertyEdit { model.endSheetEdit(keep: true) }
            // in the panel one property sheet can follow another of the same piece (Speed/Volume, then Filter): the piece
            // stays selected for the next one
            if sheet.leavesSelection, !(arrangement != .phone && ui.sheet?.leavesSelection == true) { leaveClipTools() }
        }
    }

    /// An album picker (the test's stand-in when there is one).
    @ViewBuilder private func albumPicker(exclude: Set<String>, purpose: PickPurpose = .clips, add: @escaping ([PHAsset]) -> Void) -> some View {
        if let picker {
            picker(exclude, purpose, add, { ui.sheet = nil })
        } else {
            AddClipsSheet(library: library, exclude: exclude, onAdd: add)
        }
    }

    @ViewBuilder private func sheetContent(_ sheet: EditorSheet) -> some View {
        switch sheet {
        case .addClips:
            albumPicker(exclude: Set(model.project.clips.map(\.assetIdentifier))) { assets in model.startAdding(assets, atPlayhead: true) }
        case .addClipsAtEnd:
            albumPicker(exclude: Set(model.project.clips.map(\.assetIdentifier))) { assets in model.startAdding(assets, atPlayhead: true, atEnd: true) }
        case .addOverlay:
            albumPicker(exclude: [], purpose: .overlay) { assets in Task { await model.addOverlays(assets) } }
        case .addVideoSound:
            albumPicker(exclude: [], purpose: .sound) { assets in Task { await model.addVideoSounds(assets) } }
        case .dissolve(let spot):
            DissolveSheet(current: spot.active, style: spot.style) { style, seconds, everywhere in
                model.setTransition(style, seconds: seconds, afterCutID: spot.cutID, everywhere: everywhere)
            }
            .bkSheetHeight(330)
            .presentationBackgroundInteraction(.enabled(upThrough: .height(330)))
            .presentationBackground(Color(white: 0.11))
        case .subtitle(let part):
            if let subtitle = model.selectedSubtitle {
                SubtitleSheet(part: part, text: subtitle.text, style: model.subtitleStyle(for: subtitle), apply: { text, style in model.applySubtitle(text: text, style: style) },
                              saveDefault: { model.saveSubtitleDefault($0) },
                              cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) },
                              splitAt: { at in let id = subtitle.id; DispatchQueue.main.async { model.splitSubtitleAtCursor(id: id, textAt: at) } })
                    .onAppear { model.beginSheetEdit() }
                    // small, so the preview stays in view above it; with the style sheet open the subtitle can still be
                    // dragged and pinched on the preview
                    .bkSheetHeight(part == .text ? 170 : 330)
                    .presentationBackgroundInteraction(.enabled(upThrough: .height(330)))
            }
        case .subtitleList:
            SubtitleListSheet(model: model,
                              onAdd: { _ = model.addSubtitle() },
                              onImportSRT: { ui.sheet = nil; ui.filePick = .srt },
                              onClose: { ui.sheet = nil })
                .onAppear { model.beginSheetEdit() }
                // low enough that the preview and the playhead stay in view; tapping a line moves the playhead there
                .presentationDetents([.fraction(0.45), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))
        case .subtitleTime(let request):
            SubtitleTimeSheet(request: request, playhead: model.time.seconds,
                              onApply: { start, end, push in model.setSubtitleTime(id: request.id, start: start, end: end, push: push); ui.sheet = nil },
                              onCancel: { ui.sheet = nil })
                .bkSheetHeight(360)
        case .subtitleSplit(let request):
            SubtitleSplitSheet(text: request.text, at: request.at, start: request.start, end: request.end,
                               onSplit: { cut in model.splitSelectedSubtitle(at: CMTime(seconds: request.at, preferredTimescale: 600), textAt: cut); ui.sheet = nil },
                               onCancel: { ui.sheet = nil })
                .bkSheetHeight(300)
        case .audio:
            if let clip = model.selectedAudio {
                AudioSheet(clip: clip, apply: { volume, fadeIn, fadeOut in model.applyAudioLook(volume: volume, fadeIn: fadeIn, fadeOut: fadeOut) },
                           cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .bkSheetHeight(330)
            }
        case .overlay:
            if let overlay = model.selectedOverlay {
                OverlaySheet(overlay: overlay, apply: { style, muted, volume in model.applyOverlaySettings(style, muted: muted, volume: volume) },
                             cancel: { model.endSheetEdit(keep: false) }, done: { model.endSheetEdit(keep: true) })
                    .onAppear { model.beginSheetEdit() }
                    .bkSheetHeight(460)
            }
        case .gap:
            GapSheet { seconds in model.addGap(seconds: seconds) }
                .bkSheetHeight(250)
        case .timelapse:
            if let cut = model.targetCut {
                TimelapsePanel(cut: cut, sourceFPS: model.frameRate(of: cut.clipID),
                               isLossless: { model.timelapseIsLossless($0, for: cut) },
                               apply: { model.applyTimelapse($0) })
                    .bkSheetHeight(380)
            }
        case .adjust:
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
        case .help:
            HelpView(onClose: { ui.sheet = nil })
        case .look:
            if let cut = model.targetCut {
                LookPanel(current: cut.look, still: { await model.lookStill() }, apply: { model.applyLook($0, allCuts: $1) })
                    .bkSheetHeight(560)
            }
        case .soundEffects:
            SoundEffectSheet(add: { sound in if let url = sound.url { Task { await model.addMusic(from: url, kind: .effect, named: sound.name) } } },
                             importFile: { ui.sheet = nil; ui.filePick = .soundEffect })
                .bkSheetHeight(470)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if model.project.clips.isEmpty {
                // nothing to edit yet: the start screen (docs/UX-MODEL.md), not the editor's empty bars and rows
                startTopBar
                StartScreen(library: library, recentProjects: recentProjects, addingSamples: addingSamples,
                            onChoose: { addFlow { ui.sheet = .addClips } },
                            onSamples: { addFlow { trySamples() } },
                            onOpenProject: onOpenProject, onProjects: onProjects,
                            onHelp: { ui.sheet = .help })
                    .overlay {
                        ZStack {
                            // while the first videos come in, the start screen's buttons behind the card must not start another add
                            if model.addProgress != nil { BKColor.scrim.ignoresSafeArea().contentShape(Rectangle()).onTapGesture {} }
                            statusOverlays
                        }
                    }
                    .overlay(alignment: .topLeading) { uiTestProbe }
                    .animation(.easeInOut(duration: 0.2), value: model.toast)
            } else {
                switch arrangement {
                case .phone:
                    topBar
                    preview
                    controlsRow
                    ClipStrip(model: model, onAdd: nil)
                    timelineArea
                    if settings.showHints { hintBar }
                    toolbar
                case .wideLandscape:
                    // three areas: the preview as large as it can be, the property panel beside it (what is a sheet on the
                    // phone, so the picture stays in view while it changes), and the strip, timeline and tools full width
                    topBar
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            preview
                            controlsRow
                        }
                        propertyPanel
                            .frame(width: BKLayout.sidePanel)
                            .overlay(alignment: .leading) { Rectangle().fill(BKColor.separator).frame(width: 0.5) }
                    }
                    ClipStrip(model: model, onAdd: nil)
                    timelineArea
                    if settings.showHints { hintBar }
                    toolbar
                case .widePortrait:
                    // the phone's stack, larger; a property sheet opens as a panel under the tools, not over the preview
                    topBar
                    preview
                    controlsRow
                    ClipStrip(model: model, onAdd: nil)
                    timelineArea
                    if settings.showHints { hintBar }
                    toolbar
                    if panelSheet != nil {
                        propertyPanel
                            .frame(height: min(max(windowSize.height * 0.34, 300), 440))
                            .bkHairline(.top)
                            .transition(.move(edge: .bottom))
                    }
                }
            }
        }
        .animation(BKMotion.standard, value: panelSheet?.id)
        .background(Color.black.ignoresSafeArea())
    }

    /// The start screen's bar: only the way to the projects, the settings and the guide. Close and Export come with the first video.
    private var startTopBar: some View {
        HStack(spacing: BKSpacing.sm) {
            Spacer()
            Menu {
                if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                Button { ui.sheet = .help } label: { Label(tr("How to use", "사용법"), systemImage: "questionmark.circle") }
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
        let hint = EditorGuide.hint(for: model, mediaMenu: ui.mediaMenu)
        return BKHintBar(symbol: hint.symbol, text: hint.text, stateID: hint.id, accessibilityID: "editorHint") { ui.sheet = .help }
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
        if model.looks.making {
            BKProgressCard(title: tr("Applying the filter…", "필터 입히는 중…"),
                           detail: tr("You can keep editing.", "편집은 계속할 수 있습니다."), cancelTitle: tr("Stop", "멈추기"),
                           onCancel: { model.stopMakingLooks() }, accessibilityID: "lookProgress")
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
    private var clipTools: Bool { toolbox.hasSelection }

    private var toolbox: EditorToolbox { EditorToolbox(model: model, ui: ui) }
    private func addFlow(_ present: () -> Void) { toolbox.addFlow(present) }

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
                BKChip(title: frameChipTitle, systemImage: "chevron.down", imagePlacement: .trailing, accessibilityID: "frameChip") { model.showStartCanvas = true }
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
                Button { addFlow { ui.sheet = .addClips } } label: { Label(tr("Add videos", "영상 추가"), systemImage: "plus.rectangle.on.rectangle") }
                Button { Task { await model.saveCurrentFrame() } } label: { Label(tr("Save frame as photo", "현재 프레임을 사진으로 저장"), systemImage: "camera.viewfinder") }
                if !empty { Button { model.showStartCanvas = true } label: { Label(tr("Frame shape and size…", "화면 비율·크기…"), systemImage: "aspectratio") } }
                Button { renameText = RootView.displayName(of: model.project); showRename = true } label: { Label(tr("Rename project…", "프로젝트 이름 바꾸기…"), systemImage: "pencil") }
                Divider()
                if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                Button { ui.sheet = .help } label: { Label(tr("How to use", "사용법"), systemImage: "questionmark.circle") }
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
                TimelineView(model: model, onDissolve: { ui.sheet = .dissolve($0) })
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
            case .overlay: ui.sheet = .addOverlay
            case .audio: ui.sheet = .addVideoSound
            default: break
            }
            model.showAlbumForEmpty = nil
        }
        .background(GeometryReader { geo in Color.clear.onAppear { fitOnce(geo.size.width) } })
        // The tab already let go of the selection when it was pressed, so this menu never has a selected cut to offer
        // "detach its sound" for — that action lives in the clip row's More menu, where a cut really is selected.
        .confirmationDialog(tr("Audio", "오디오"), isPresented: $ui.showAudioMenu, titleVisibility: .hidden) {
            Button(tr("Add music from Files…", "파일 앱에서 음악 추가…")) { addFlow { ui.filePick = .music } }
            Button(tr("Add sound of an album video…", "앨범 영상의 소리 추가…")) { addFlow { model.pendingEmptySeconds = nil; model.pendingEmptyStart = nil; ui.sheet = .addVideoSound } }
        }
    }

    /// The + that adds videos after the last cut. Both places use it, and only one of them shows at a time, so they share the
    /// identifier. It sits at the end of the film, so that is where the videos go; Media → Videos inserts at the playhead.
    private var addVideosButton: some View {
        Button { addFlow { ui.sheet = .addClipsAtEnd } } label: {
            Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(.black)
                .frame(width: 40, height: 40).background(Color.white, in: RoundedRectangle(cornerRadius: BKRadius.sm))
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
        let metrics = arrangement == .phone ? BKMetrics.compact : BKMetrics.regular
        return TimelineView.rulerHeight + (model.selectedCutID != nil ? TimelineView.bowTieRowHeight + TimelineView.speedLaneHeight : 0)
            + CGFloat(model.laneCount(.overlay) + model.emptyRowCount(.overlay)) * metrics.laneOverlay + 6 + (metrics.strip - 40) / 2
    }

    /// Exposes exact numbers to XCUITest (only with `-ui-test`); invisible and ignored otherwise.
    @ViewBuilder private var uiTestProbe: some View {
        if CommandLine.arguments.contains("-ui-test") { UITestProbe(model: model) }
    }

    private func fitOnce(_ width: CGFloat) {
        // (a wide window keeps its first fit too: turning the iPad does not refit a timeline that may have been zoomed)
        guard viewportWidth == 0 else { return }
        viewportWidth = width
        model.fit(width: width - 64)
    }

    /// Two levels. The main row is what a first-time editor needs (Split, Delete, Text, Music) with the rest behind More;
    /// a selected piece has its own row with a back arrow (Split, Join, Transition, Speed/Volume, Delete, …).
    private var toolbar: some View {
        let clipTools = clipTools
        // the tools scroll sideways (no More menus); the way back and undo / redo stay put at the ends
        return BKScrollingToolRow(row: String(describing: toolbox.context)) {
            if clipTools || ui.mediaMenu {
                BKBackTool { if clipTools { leaveClipTools() } else { ui.mediaMenu = false } }.frame(width: 40)
                BKToolRowDivider()
            }
        } tools: {
            // the rows themselves are data: `EditorToolbox.tools(for:)`
            ForEach(toolbox.tools) { item in
                tool(item.symbol, item.title, disabled: item.disabled, why: item.why, label: item.label, id: item.accessibilityID, action: item.action)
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
        .onChange(of: clipTools) { _, on in if on { ui.mediaMenu = false } }
    }

    /// "Downloading from iCloud 40%" while a video comes down; nil when it is already on the device.
    static func progressDetail(_ p: EditorModel.AddProgress) -> String? {
        guard let f = p.download, f < 1 else { return p.total > 1 ? tr("Video \(min(p.done + 1, p.total)) of \(p.total)", "\(p.total)개 중 \(min(p.done + 1, p.total))번째") : nil }
        let percent = Int((f * 100).rounded())
        return tr("Downloading from iCloud \(percent)%", "iCloud에서 내려받는 중 \(percent)%")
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

    private func leaveClipTools() {
        model.clearSelection()
    }

    /// `why` is said in a toast when the tool is tapped while it is off (EditorGuide.Why).
    private func tool(_ symbol: String, _ title: String, disabled: Bool, why: String? = nil, label: String? = nil, id: String? = nil, action: @escaping () -> Void) -> some View {
        BKToolItem(systemImage: symbol, title: title, isEnabled: !disabled, spokenTitle: label, accessibilityID: id,
                   onDisabledTap: why.map { text in { model.flash(text) } }, action: action)
            .frame(width: (arrangement == .phone ? BKMetrics.compact : BKMetrics.regular).scrollTool)
    }
}

/// How the editor is laid out: the phone's stack (also every narrow iPad window: Split View, small Stage Manager windows),
/// or, in a wide window, three areas side by side (landscape) or the stack with a bottom panel (portrait).
enum EditorArrangement { case phone, wideLandscape, widePortrait }

// MARK: - Wide windows (iPad) and the hardware keyboard

extension EditorView {
    var arrangement: EditorArrangement {
        guard horizontalSizeClass == .regular, windowSize != .zero else { return .phone }
        return windowSize.width > windowSize.height ? .wideLandscape : .widePortrait
    }

    /// The sheets that become the property panel in a wide window. The album pickers and the guide stay sheets: they are
    /// whole screens of their own, not settings of the piece on the timeline.
    func showsInPanel(_ sheet: EditorSheet) -> Bool {
        guard arrangement != .phone else { return false }
        switch sheet {
        case .addClips, .addClipsAtEnd, .addOverlay, .addVideoSound, .help: return false
        default: return true
        }
    }

    var panelSheet: EditorSheet? { ui.sheet.flatMap { showsInPanel($0) ? $0 : nil } }

    /// What `.sheet` presents: every sheet on the phone, only the ones that are not in the panel in a wide window.
    var systemSheet: Binding<EditorSheet?> {
        Binding(get: { ui.sheet.flatMap { showsInPanel($0) ? nil : $0 } }, set: { ui.sheet = $0 })
    }

    /// Which pieces are selected, as one value to watch.
    var selectionKey: String {
        [model.selectedCutID, model.selectedGapCutID, model.selectedSubtitleID, model.selectedAudioID, model.selectedOverlayID]
            .map { $0?.uuidString ?? "-" }.joined(separator: "|")
    }

    /// The panel stays open while the timeline is used (a sheet covered it on the phone): picking another piece of the
    /// same kind ends the edit of the first as its own undo step and shows the new one's settings; picking something the
    /// panel cannot show, or nothing, closes it — without letting go of the new selection.
    func panelSelectionChanged() {
        guard let sheet = panelSheet, sheet.leavesSelection else { return }
        model.endSheetEdit(keep: true)
        let hasSubject: Bool = switch sheet {
        case .subtitle: model.selectedSubtitle != nil
        case .audio: model.selectedAudio != nil
        case .overlay: model.selectedOverlay != nil
        default: model.selectedCutID != nil
        }
        if !hasSubject {
            ui.sheet = nil
            ui.closing.removeAll()
        }
    }

    /// The property panel: the open sheet's content with a close button above it, or a line saying what it is for.
    @ViewBuilder var propertyPanel: some View {
        VStack(spacing: 0) {
            if let sheet = panelSheet {
                HStack {
                    Spacer()
                    Button { ui.sheet = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BKColor.onMediaSecondary)
                            .frame(width: BKHit.icon, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Close", "닫기"))
                    .accessibilityIdentifier("panelClose")
                }
                .padding(.horizontal, BKSpacing.xs)
                panelBody(sheet)
                    // a new piece is a new panel (its edit begins in onAppear, as a sheet's does)
                    .id("\(sheet.id)|\(selectionKey)")
                    .environment(\.bkPanelClose, { ui.sheet = nil })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                Spacer()
                VStack(spacing: BKSpacing.sm) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 26)).foregroundStyle(BKColor.onMediaTertiary)
                    Text(tr("Pick a cut, a subtitle or a sound, then a tool: its settings open here, beside the picture.",
                            "컷·자막·소리를 고르고 도구를 누르면, 설정이 미리보기 옆 여기에 열립니다."))
                        .font(BKFont.caption).foregroundStyle(BKColor.onMediaSecondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, BKSpacing.xl)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("panelEmpty")
                Spacer()
            }
        }
        .background(Color(white: 0.11))
    }

    /// A sheet's content in the panel. The short ones scroll when the panel is lower than the sheet was; the ones with a
    /// list or a scroll of their own fill it.
    @ViewBuilder func panelBody(_ sheet: EditorSheet) -> some View {
        switch sheet {
        case .subtitle, .subtitleList, .look, .soundEffects:
            sheetContent(sheet)
        default:
            ScrollView { sheetContent(sheet) }.scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: Keyboard


    /// A text is being typed: the subtitle sheets and the rename alert. Space, Delete and the arrows are the text's then.
    var isTyping: Bool {
        if showRename { return true }
        switch ui.sheet {
        case .subtitle, .subtitleList, .subtitleTime, .subtitleSplit: return true
        default: return false
        }
    }

    /// Something modal covers the editor (an album, the guide, the frame, output and export sheets): no shortcut acts behind it.
    var isCovered: Bool {
        if let sheet = ui.sheet, !showsInPanel(sheet) { return true }
        return model.showStartCanvas || model.showOutputOptions || model.exportStage != .idle || ui.filePick != nil
            || ui.showImagePicker || confirmRevert || confirmDiscard
    }

    /// The shortcuts call what the buttons call; nothing here edits on its own.
    var keyActions: EditorKeyActions {
        let model = model, ui = ui, undoManager = undoManager
        let ready = model.loadState == .ready && !model.project.clips.isEmpty
        let free = ready && !isCovered && !showFullScreen
        let typing = isTyping
        return EditorKeyActions(
            canPlay: ready && !isCovered && !typing,
            canStep: ready && !isCovered && !typing,
            canEdit: free && !typing,
            canUndo: typing ? (undoManager?.canUndo ?? false) : (free && model.canUndo),
            canRedo: typing ? (undoManager?.canRedo ?? false) : (free && model.canRedo),
            canDuplicate: free && !typing && model.canDuplicateTarget,
            canExport: free && !typing && model.project.hasKeptCuts,
            canEscape: ready && !isCovered,
            togglePlay: { model.togglePlay() },
            undo: { if typing { undoManager?.undo() } else { model.undo() } },
            redo: { if typing { undoManager?.redo() } else { model.redo() } },
            split: { model.split() },
            delete: {
                // the selected piece of whatever kind; with nothing selected, the cut under the playhead (Delete on the tool row)
                if model.selectedSubtitleID != nil { model.removeSelectedSubtitle() }
                else if model.selectedAudioID != nil { model.removeSelectedAudio() }
                else if model.selectedOverlayID != nil { model.removeSelectedOverlay() }
                else if model.selectedGapCutID != nil { model.removeSelectedGap() }
                else if let cut = model.targetCut, !cut.isDeleted { model.toggleDeleteOfTarget() }
            },
            stepFrames: { model.stepFrame($0) },
            stepSeconds: { model.scrub(to: model.time + CMTime(seconds: Double($0), preferredTimescale: 600)) },
            duplicate: { model.duplicateTargetCut() },
            export: { Task { await model.openOutputOptions() } },
            escape: {
                if ui.sheet != nil { ui.sheet = nil }
                else if ui.mediaMenu { ui.mediaMenu = false }
                else { model.clearSelection() }
            })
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
