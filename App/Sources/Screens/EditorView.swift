import BOKKICore
import Photos
import PhotosUI
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Resolve each section on its own SwiftUI body evaluation. Returning chained
/// opaque types here previously exhausted the device stack before the first frame.
private struct EditorSection: View {
    let build: () -> AnyView
    var body: some View { build() }
}

// Keep shortcut availability local. Observing the mode on editorStage
// rebuilt the preview, timeline and toolbar together on every turn.
private struct EditorShortcuts: ViewModifier {
    let active: Bool
    let makeActions: () -> EditorKeyActions

    func body(content: Content) -> some View {
        let actions = makeActions()
        content
            .focusedSceneValue(\.editorKeys, actions)
            .background(EditorKeyCatcher(active: active, actions: actions).frame(width: 1, height: 1))
    }
}

struct EditorView: View {
    @State var model: EditorModel
    let library: PhotoLibrary
    let incoming: IncomingMovies
    let creator: CreatorInbox
    let canReceive: Bool
    @State private var offeredMovie: IncomingMovies.Request?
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
    @State private var directoryOpen = false
    @State private var pendingTool: EditorTool?
    @State private var ui = EditorUI(sheet: CommandLine.arguments.contains("-home") ? .addClips : nil)
    /// Loading the bundled sample videos.
    @State private var addingSamples = false
    @State private var logShareURL: URL?
    @State private var pickedImage: PhotosPickerItem?
    @State private var sceneItems: [PhotosPickerItem] = []
    @State private var lesson = 0
    @State private var dismissedHints = Set<String>()
    @State private var choosingTips = false
    @State private var confirmRevert = false
    /// The name being typed in "Rename project…" (nil: the alert is closed).
    @State private var renameText = ""
    @State private var showRename = false
    @State private var viewportWidth: CGFloat = 0
    @State private var pageOffset: CGFloat = 0
    @State private var loadAttempt = 0
    /// The window's size class and size pick the arrangement (`EditorArrangement`): a narrow window is the phone layout.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var deckTextSize
    @Environment(\.undoManager) private var undoManager
    @State private var windowSize: CGSize = .zero

    private var editorStage: some View {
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
                ScrollView {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                        Text(message).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        if model.project.isCreatorProject {
                            Text(tr("Check that the original shots are available on this device. Your saved edit is unchanged.",
                                    "이 기기의 사진 앱에서 원본을 확인해 주세요. 저장된 편집은 그대로 남아 있어요."))
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            if let settings = URL(string: UIApplication.openSettingsURLString) {
                                Link(tr("Check Photos access", "사진 접근 설정 확인"), destination: settings)
                            }
                        }
                        Button(tr("Try again", "다시 시도")) {
                            library.refreshAuthorization()
                            loadAttempt += 1
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("retryProjectLoad")
                        Button(tr("Close", "닫기"), action: onClose).buttonStyle(.bordered)
                    }.padding(24).frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize)
            case .ready:
                EditorSection { AnyView(self.content) }
            }
        }
        // the keyboard of the subtitle sheet must not squeeze the editor: the preview (the only flexible part) shrank to
        // nothing and the words being typed could not be seen on the picture (2026-12-02); the sheet covers the lower rows instead
        .ignoresSafeArea(.keyboard)
        .preferredColorScheme(.dark)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        .environment(\.bkMetrics, arrangement == .phone ? .compact : .regular)
        .modifier(EditorShortcuts(active: !isTyping && !isCovered, makeActions: { self.keyActions }))
        .onChange(of: ui.sheet?.id) { _, _ in
            // a panel has no dismiss animation to wait for: its closing work runs at once (a sheet's runs in onDismiss)
            if arrangement != .phone { sheetsClosed() }
        }
    }

    private var monitoredEditor: some View {
        EditorSection { AnyView(self.editorStage) }
        .onChange(of: lesson == 0 ? [] : model.project.cuts) { old, new in
            guard lesson != 0 else { return }
            guard !new.isEmpty else { lesson = 0; return }
            let removed = Set(old.filter(\.isDeleted).map(\.id))
            if new.contains(where: { !$0.isDeleted && removed.contains($0.id) }) {
                lesson = 4
            } else if new.contains(where: { $0.isDeleted && !removed.contains($0.id) }) {
                lesson = 3
            } else if lesson != 4 {
                if new.contains(where: \.isDeleted) { lesson = 3 }
                else { lesson = Set(new.map(\.clipID)).count < new.count ? 2 : 1 }
            }
        }
        .onChange(of: model.exportStage) { _, stage in
            if case .done = stage { lesson = 0 }
        }
        .sensoryFeedback(.success, trigger: model.exportStage) { previous, next in
            guard case .done = next else { return false }
            if case .done = previous { return false }
            return true
        }
        .onChange(of: selectionKey) { _, _ in panelSelectionChanged() }
        .task(id: loadAttempt) {
            // the task runs again when the editor reappears (after a full-screen cover): the loaded project stays as it is
            guard model.loadState != .ready else { return }
            await model.load()
            guard !Task.isCancelled, model.loadState == .ready else { return }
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
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.trimThumbnails(pressure: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .bokkiWillSwitchLanguage)) { _ in model.autosaveNow() }
    }

    private var editorDialogs: some View {
        EditorSection { AnyView(self.monitoredEditor) }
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
        .sheet(isPresented: $directoryOpen, onDismiss: {
            let tool = pendingTool
            pendingTool = nil
            if let tool {
                ui.mediaMenu = false
                tool.action()
            }
        }) {
            EditorToolDirectory(toolbox: toolbox) { pendingTool = $0 }
        }
        .sheet(item: systemSheet, onDismiss: sheetsClosed) { sheet in sheetContent(sheet) }
    }

    private var canPresentImport: Bool {
        guard canReceive, scenePhase == .active, model.loadState == .ready,
              !isCovered, !showFullScreen, ui.sheet == nil, !ui.chooseScenes, !addingSamples,
              !showRename, !ui.showAudioMenu, model.pendingSRT == nil, model.timelapseFailure == nil,
              logShareURL == nil, model.errorMessage == nil, model.addProgress == nil else { return false }
        return true
    }

    private var nextMovieID: UUID? {
        canPresentImport && !creator.wantsProjects ? incoming.first?.id : nil
    }

    private func acceptMovie(_ request: IncomingMovies.Request) {
        guard incoming.begin(request) else { return }
        model.switchPage(to: .cuts)
        if model.isPlaying { model.pause() }
        let editID = model.project.id
        model.addProgress = .init(done: 0, total: 1, download: nil)
        model.addTask = Task {
            defer {
                model.addProgress = nil
                incoming.finish(request)
            }
            if !library.hasAccess { await library.requestAccess() }
            guard library.hasAccess else {
                model.errorMessage = tr("Allow Photos access before adding this movie.", "이 영상을 추가하려면 사진 접근을 허용해 주세요.")
                return
            }
            var saved = false
            let savedNotice = tr("The copy is in Photos. You can add it from there.",
                                 "사본은 사진 앱에 저장됐어요. 사진 앱에서 다시 선택할 수 있어요.")
            do {
                try Task.checkCancellation()
                let result = try await ExternalVideoImport.add(request.url, library: library, nativeOnly: true)
                saved = true
                try Task.checkCancellation()
                let clips = try await model.makeClips([result.asset])
                guard model.project.id == editID else { throw CancellationError() }
                let inserted = try await model.insertPrepared(clips, atEnd: true)
                if !inserted {
                    model.errorMessage = savedNotice
                }
            } catch is CancellationError {
                model.flash(saved ? savedNotice : tr("Import cancelled", "가져오기를 취소했어요."))
            } catch {
                model.errorMessage = saved ? error.localizedDescription + "\n" + savedNotice : error.localizedDescription
            }
        }
    }

    private var canShowCreator: Bool {
        guard creator.wantsProjects, offeredMovie == nil else { return false }
        if case .failed = model.loadState { return canReceive && scenePhase == .active }
        return canPresentImport
    }

    private var incomingPrompt: some View {
        EditorSection { AnyView(self.editorDialogs) }
            .task(id: canShowCreator) {
                guard canShowCreator else { return }
                if model.isPlaying { model.pause() }
                onProjects?()
            }
            .task(id: nextMovieID) {
                guard let id = nextMovieID else { return }
                // Let a cold launch restore its project and any previous alert finish dismissing.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, id == nextMovieID else { return }
                offeredMovie = incoming.first
            }
            .alert(tr("Open in BOKKI Editor?", "BOKKI Editor에서 열까요?"),
                   isPresented: Binding(get: { offeredMovie != nil }, set: { if !$0 { offeredMovie = nil } }),
                   presenting: offeredMovie) { request in
                Button(tr("Add to Photos and edit", "사진에 저장하고 편집")) { acceptMovie(request) }
                Button(tr("Cancel", "취소"), role: .cancel) { incoming.finish(request) }
            } message: { request in
                let name = request.url.lastPathComponent
                Text(model.project.cuts.isEmpty
                     ? tr("Save a copy of \(name) in Photos and start editing.", "\(name) 사본을 사진 보관함에 저장하고 편집을 시작해요.")
                     : tr("Save a copy of \(name) in Photos and append it to this edit.", "\(name) 사본을 사진 보관함에 저장하고 현재 편집의 맨 뒤에 붙여요."))
            }
    }

    private var mediaPickers: some View {
        EditorSection { AnyView(self.incomingPrompt) }
        .photosPicker(isPresented: $ui.chooseScenes, selection: $sceneItems, maxSelectionCount: nil, selectionBehavior: .ordered,
                      matching: .any(of: [.videos, .images]), photoLibrary: .shared())
        .onChange(of: sceneItems) { _, items in
            guard !items.isEmpty else { return }
            sceneItems = []
            Task {
                if !library.hasAccess { await library.requestAccess() }
                let assets = items.compactMap { $0.itemIdentifier.flatMap { library.asset(id: $0) } }
                guard assets.count == items.count else {
                    model.errorMessage = tr("Give BOKKI access to all selected items in Photos settings and try again.", "사진 접근 설정에 선택한 항목을 추가하고 다시 시도해 주세요.")
                    return
                }
                model.startAdding(assets, atPlayhead: true)
            }
        }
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
    }

    var body: some View {
        EditorSection { AnyView(self.mediaPickers) }
        .onChange(of: model.propertiesRequest) { _, kind in
            guard let kind else { return }
            switch kind { case .subtitle: ui.sheet = .subtitle(.text); case .audio: ui.sheet = .audio; case .overlay: ui.sheet = .overlay }
            model.propertiesRequest = nil
        }
        .sheet(item: $ui.pagePanel) { PagePanelView(model: model, panel: $0) }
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
        if !library.hasAccess {
            AccessView(library: library)
        } else if let picker {
            picker(exclude, purpose, add, { ui.sheet = nil })
        } else {
            AddClipsSheet(library: library, exclude: exclude, onAdd: add)
        }
    }

    @ViewBuilder private func sheetContent(_ sheet: EditorSheet) -> some View {
        switch sheet {
        case .speechStudio: SpeechStudio(model: model)
        case .stickers: StickerShelf(model: model)
        case .removedScenes: RemovedScenes(model: model)
        case .reviewDeleted(let cut): RemovedScenes(model: model, review: cut)
        case .cameraInfo: CaptureDetails(model: model)
        case .placeCard: PlaceCardSheet(model: model)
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
        case .framing:
            if let cut = model.targetCut {
                FrameControls(model: model, cutID: cut.id, draft: model.targetClipAdjust, fill: model.targetClipFills == true)
            }
        case .adjust:
            // the clip panel sits low, like the editors' bottom panel: the preview stays in view and keeps playing changes
            if let cut = model.targetCut, let run = model.project.speedGroupRange(ofCut: cut.id) {
                ClipPanel(cut: cut, soundOnly: model.page == .sound, curve: model.targetSpeedCurve,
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
            HelpView(currentTip: model.page == .cuts && !model.project.cuts.isEmpty ? EditorGuide.hint(for: model, mediaMenu: ui.mediaMenu).text : nil, onClose: { ui.sheet = nil })
        case .look:
            if let cut = model.targetCut {
                LookPanel(current: cut.look, tab: ui.colorTab,
                          allowLog: model.captureInfo[cut.clipID]?.capture.lookApplied != true &&
                            model.captureInfo[cut.clipID]?.capture.calibrationApplied != true &&
                            model.project.clip(cut.clipID)?.assetIdentifier.hasPrefix("bokki-render:") != true,
                          still: { await model.lookStill() }, apply: { model.applyLook($0, allCuts: $1, sameSource: $2) })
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
            if model.sourceRail.clips.isEmpty {
                // nothing to edit yet: the start screen (docs/UX-MODEL.md), not the editor's empty bars and rows
                startTopBar
                StartScreen(library: library, recentProjects: recentProjects, addingSamples: addingSamples,
                            onChoose: { addFlow { ui.chooseScenes = true } },
                            onAlbum: { addFlow { ui.sheet = .addClips } },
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
                EditorSection { AnyView(self.topBar) }
                if arrangement == .wideLandscape {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            EditorSection { AnyView(self.preview) }
                            EditorSection { AnyView(self.controlsRow) }
                        }
                        EditorSection { AnyView(self.propertyPanel) }
                            .frame(width: BKLayout.sidePanel)
                            .overlay(alignment: .leading) { Rectangle().fill(BKColor.separator).frame(width: 0.5) }
                    }
                } else {
                    EditorSection { AnyView(self.preview) }
                    EditorSection { AnyView(self.controlsRow) }
                }
                editingDeck
            }
        }
        .animation(BKMotion.standard, value: panelSheet?.id)
        .background(Color.black.ignoresSafeArea())
    }

    // Budget the bottom deck from the window alone. Selection, tips, clip count
    // and lane changes must never renegotiate the player's bounds.
    private var editingDeck: some View {
        let metrics = arrangement == .phone ? BKMetrics.compact : BKMetrics.regular
        let dock = metrics.toolRow + 44
        let strip = metrics.strip + BKLayout.ruler + 20
        let preferred = strip + metrics.clipStrip + TimelineView.bowTieRowHeight + TimelineView.speedLaneHeight + 44 + BKSpacing.xs
        let available = windowSize.height - BKLayout.topBar - 44 - dock
        let tracks = min(preferred, max(64, available - max(76, windowSize.height * 0.28)))
        let panel = arrangement == .widePortrait && panelSheet != nil
        let panelHeight = min(320, dock + max(0, tracks - strip))
        return VStack(spacing: 0) {
            EditorSection { AnyView(self.trackViewport(height: panel ? tracks + dock - panelHeight : tracks,
                                                         normalHeight: preferred)) }
            if panel {
                EditorSection { AnyView(self.propertyPanel) }
                    .frame(height: panelHeight)
                    .bkHairline(.top)
            } else {
                HStack(spacing: 0) {
                    EditorPageDial(model: model, ui: ui)
                    VStack(spacing: 0) {
                        EditorSection { AnyView(self.editorModeBar) }
                            .frame(height: 44)
                        EditorSection { AnyView(self.toolbar) }
                    }
                }
                .frame(height: dock)
                .background(EditorInk.dock)
            }
        }
        .frame(height: tracks + dock)
    }

    // Do not attach another pan recognizer or remeasure a scrolling host on
    // every dial turn when the full set of single-track controls already fits.
    @ViewBuilder private func trackViewport(height: CGFloat, normalHeight: CGFloat) -> some View {
        let compactContent = !model.hasExtraTracks && model.sceneNotes.isEmpty &&
            lesson == 0 && deckTextSize <= .large && !choosingTips
        if compactContent && height >= normalHeight {
            trackRows.frame(height: height)
        } else {
            ScrollView(.vertical) { trackRows }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .defaultScrollAnchor(.center, for: .alignment)
                .frame(height: height)
        }
    }

    private var trackRows: some View {
        VStack(spacing: 0) {
            ClipStrip(model: model, onAdd: nil)
            EditorSection { AnyView(self.timelineArea) }
            EditorSection { AnyView(self.cutGuidance) }
        }
    }

    @ViewBuilder private var cutGuidance: some View {
        if model.page == .cuts {
            if !model.sceneNotes.isEmpty { SceneNoteStrip(model: model) }
            if settings.showHints || lesson > 0 { hintBar }
        }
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
        return Group {
            if lesson > 0, !addingSamples, model.addProgress == nil {
                HStack {
                    Text(lessonText).font(BKFont.subhead).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("sampleStep-\(lesson)")
                    Button(tr("Skip", "건너뛰기")) { lesson = 0 }.font(BKFont.caption)
                        .frame(minHeight: 44).accessibilityIdentifier("skipLesson")
                }.padding(.horizontal, 14).foregroundStyle(EditorInk.muted)
            } else if !dismissedHints.contains(hint.id) {
                HStack(spacing: 0) {
                    if choosingTips {
                        Button { choosingTips = false; dismissedHints.insert(hint.id) } label: {
                            Text(tr("Dismiss this tip", "이 팁 닫기")).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        Button { choosingTips = false; settings.showHints = false } label: {
                            Text(tr("Turn off tips", "모든 팁 끄기")).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        Button { choosingTips = false } label: {
                            Text(tr("Cancel", "취소")).frame(minWidth: 64, minHeight: 44)
                        }.foregroundStyle(.secondary)
                    } else {
                        BKHintBar(text: hint.text, stateID: hint.id, accessibilityID: "editorHint") { ui.sheet = .help }
                        Button { choosingTips = true } label: { Image(systemName: "xmark.circle").frame(width: 44, height: 44) }
                            .accessibilityLabel(tr("Hide tips", "팁 숨기기"))
                    }
                }
                .font(.subheadline)
                .onChange(of: hint.id) { choosingTips = false }
            }
        }
    }

    private var lessonText: String {
        switch lesson {
        case 1: tr("1/4  Tap Split to make two scenes.", "1/4  분할을 눌러 장면을 둘로 나눠 보세요.")
        case 2: tr("2/4  Tap Delete. Your original is safe.", "2/4  삭제를 눌러 보세요. 원본은 그대로예요.")
        case 3: tr("3/4  Open Removed, play a scene and restore it.", "3/4  위의 지운 장면에서 재생하고 복원해 보세요.")
        default: tr("4/4  Save, then play the saved video.", "4/4  저장한 뒤 완성 영상을 재생해 보세요.")
        }
    }

    /// Laid over the picture, or over the start screen while the first videos come in: the adding card and the toast.
    @ViewBuilder private var statusOverlays: some View {
        if let p = model.addProgress {
            BKProgressCard(title: Self.progressTitle(p),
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
        let empty = model.sourceRail.clips.isEmpty
        return HStack(spacing: BKSpacing.sm) {
            // every edit is saved by itself: closing keeps it and starts the next one empty
            BKIconButton(systemImage: "xmark", style: .plain, accessibilityLabel: tr("Close", "닫기")) {
                // a running export belongs to this project: it stops with the editor (a save to Photos already under way finishes)
                model.autosaveNow(); model.cancelExport(); onClose()
            }
            if !empty && (model.page == .cuts || model.page == .captions) {
                Button {
                    if model.page == .captions { ui.pagePanel = .ratio }
                    else { model.showStartCanvas = true }
                } label: {
                    Text(frameChipTitle).font(.subheadline.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .foregroundStyle(EditorInk.muted)
                .accessibilityIdentifier("frameChip")
                .accessibilityLabel(tr("Frame shape and size", "화면 비율·크기"))
                .accessibilityValue(frameChipTitle)
            }
            Spacer()
            let removed = model.page == .cuts ? model.stripClips.removed : 0
            if removed > 0 {
                Button {
                    if model.isPlaying { model.pause() }
                    ui.sheet = .removedScenes
                } label: {
                    Label(tr("Removed \(removed)", "지운 장면 \(removed)"), systemImage: "clock.arrow.circlepath")
                        .font(BKFont.caption).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(EditorInk.paper)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("removedScenes")
            }
            if !empty && removed == 0 {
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
                Button {
                    model.pause()
                    directoryOpen = true
                } label: { Label(tr("Editing tools", "편집 도구"), systemImage: "square.grid.2x2") }
                if model.page == .cuts || model.page == .finish, model.project.isCreatorProject,
                   model.project.overlayList.contains(where: { model.project.clip($0.clipID)?.creatorPhotoID != nil }) {
                    Button {
                        // Creator photos are overlays. Keep the shortcut in Cuts, but let Decor
                        // own the change and its undo, just like other overlay edits.
                        model.switchPage(to: .finish)
                        guard model.page == .finish else { return }
                        model.pause()
                        if model.perform({ edit in
                            let ids = Set(edit.clips.filter { $0.creatorPhotoID != nil }.map(\.id))
                            edit.overlays?.removeAll { ids.contains($0.clipID) }
                            if edit.overlays?.isEmpty == true { edit.overlays = nil }
                            let keep = Set(edit.cuts.map(\.clipID) + edit.audioList.compactMap(\.clipID))
                            edit.clips.removeAll { ids.contains($0.id) && !keep.contains($0.id) }
                            edit.touchNow()
                        }) {
                            model.clearSelection()
                            model.flash(tr("Photos hidden. Undo brings them back.", "사진을 뺐어요. 되돌리기로 다시 넣을 수 있어요."))
                        }
                    } label: { Label(tr("Exclude Creator photos", "Creator 사진 제외"), systemImage: "photo.badge.minus") }
                    .accessibilityIdentifier("excludeCreatorPhotos")
                }
                if !model.bokkiSources.isEmpty {
                    Button {
                        model.pause()
                        ui.sheet = .cameraInfo
                    } label: { Label(tr("BOKKI shooting details", "BOKKI 촬영 정보"), systemImage: "camera.aperture") }
                    .accessibilityIdentifier("cameraInfo")
                }
                if model.page == .cuts {
                    Button { addFlow { ui.chooseScenes = true } } label: { Label(tr("Add videos & photos", "영상·사진 추가"), systemImage: "photo.on.rectangle.angled") }
                }
                if removed > 0 {
                    Button { model.cycleGrid() } label: { Label(tr("Grid (\(gridLabel))", "그리드 (\(gridLabel))"), systemImage: "grid") }
                }
                if model.page == .cuts { Button { addFlow { ui.sheet = .addClips } } label: { Label(tr("Add videos", "영상 추가"), systemImage: "plus.rectangle.on.rectangle") } }
                Button { Task { await model.saveCurrentFrame() } } label: { Label(tr("Save frame as photo", "현재 프레임을 사진으로 저장"), systemImage: "camera.viewfinder") }
                if !empty && model.page == .cuts { Button { model.showStartCanvas = true } label: { Label(tr("Frame shape and size…", "화면 비율·크기…"), systemImage: "aspectratio") } }
                Button { renameText = RootView.displayName(of: model.project); showRename = true } label: { Label(tr("Rename project…", "프로젝트 이름 바꾸기…"), systemImage: "pencil") }
                Divider()
                if let onProjects { Button(action: onProjects) { Label(tr("Projects", "프로젝트"), systemImage: "folder") } }
                if let onSettings { Button(action: onSettings) { Label(tr("Settings", "설정"), systemImage: "gearshape") } }
                Button { ui.sheet = .help } label: { Label(tr("How to use", "사용법"), systemImage: "questionmark.circle") }
                Divider()
                Button(role: .destructive) { confirmRevert = true } label: { Label(tr("Revert to original", "원본으로 되돌리기"), systemImage: "arrow.counterclockwise") }
                    .disabled(model.page != .cuts || model.project.cuts.count == model.project.clips.count && !model.project.cuts.contains { $0.isDeleted || $0.needsRender || $0.transitionOut != nil })
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18, weight: .medium))
                    .frame(width: BKHit.iconDense, height: BKHit.iconDense)
            }
            .tint(.white)
            .accessibilityLabel(tr("More", "더 보기"))
            // Export is on the bar, not in the menu: it is what the edit is for
            Button {
                Task { await model.openOutputOptions() }
            } label: {
                Text(tr("Save", "저장")).font(.headline)
                    .foregroundStyle(model.project.hasKeptCuts ? EditorInk.accent : EditorInk.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.project.hasKeptCuts)
            .accessibilityIdentifier("exportVideo")
        }
        .padding(.horizontal, BKSpacing.sm)
        .frame(height: BKLayout.topBar)
    }

    private var gridLabel: String {
        switch model.grid { case .off: tr("Off", "끔"); case .thirds: "3×3"; case .quarters: "4×4"; case .sixths: "6×6"; case .cross: "+" }
    }

    /// What the frame chip says: the output preset or the video's own size, like "1080P" / "4K".
    private var frameChipTitle: String {
        if let size = model.canvasDisplaySize {
            return Self.shortSize("\(Int(size.width))×\(Int(size.height))")
        }
        switch model.outputPreset {
        case .uhd2160: return "4K"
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
    private var pagesBySwipe: Bool { model.selectedCutID == nil && !model.pictureCropMode && (model.sourceRail.order.count > 1 || onAlbumStep != nil) && model.selectedLayer == nil }

    @State private var showFullScreen = false

    private var editingPicture: Bool {
        model.selectedCutID != nil && model.page == .cuts && model.selectedLayer == nil && !model.pictureCropMode && model.targetCut?.isDeleted == false
    }

    private var preview: some View {
        ZStack {
            Color.black
            EditorPlayer(model: model)
                .allowsHitTesting(false)
                .accessibilityHidden(editingPicture)
            if editingPicture, let cut = model.targetCut {
                PictureGestures(model: model, cutID: cut.id, initial: model.targetClipAdjust)
                    .id(cut.id)
            }
            StillLayers(model: model)
            EditorSection { AnyView(SubtitleOverlay(model: self.model).allowsHitTesting(self.model.page == .captions)) }
            CanvasGuide(model: model)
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
                    if model.sourceRail.order.count <= 1, let step = onAlbumStep, let assetID = model.project.clips.first?.assetIdentifier {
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
        .previewAccessibility(!editingPicture, next: { _ = model.stepClip(1) }, previous: { _ = model.stepClip(-1) })
        // after the preview's accessibility: the toast and the progress card stay their own elements (a container id would fold them in)
        .overlay { ZStack { statusOverlays } }
        .fullScreenCover(isPresented: $showFullScreen) { FullScreenPreview(model: model) { showFullScreen = false } }
    }

    /// The time of the playhead over the length of the edit, like 00:03 / 00:12, counted in the edit (deleted footage is not counted).
    /// (The exact/re-encoded split is in the export sheet.)
    private var timeBadge: some View {
        let deleted = model.targetCut?.isDeleted == true
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Text(Self.clock(model.editTime)).foregroundStyle(.white)
                Text("/").foregroundStyle(.white.opacity(0.4))
                Text(Self.clock(model.editDuration)).foregroundStyle(.white.opacity(0.6))
            }
            .font(BKFont.mono)
            if deleted {
                Text(tr("Deleted", "삭제됨")).font(.caption2.weight(.semibold)).foregroundStyle(EditorInk.accent)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(formatTime(model.time))
        .accessibilityValue(deleted ? tr("Deleted", "삭제됨") : "")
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
            leading: { if model.sourceRail.clips.isEmpty { infoLine } else { timeBadge } },
            trailing: { editHistoryControls }
        )
    }

    /// Full screen, at the right end of the transport row (undo and redo are at the end of the tool row).
    private var editHistoryControls: some View {
        HStack(spacing: 0) {
            if !model.sourceRail.clips.isEmpty {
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
                        if model.page == .cuts, let x = endPlusX { addVideosButton.offset(x: x, y: addTileTop) }
                    }
                // the + that adds more videos to the project, at the end of the picture track: only while the end of
                // the film is off screen, so there is one + at a time. It keeps its place so the timeline width stays put.
                addVideosButton
                    .padding(.top, addTileTop)
                    .opacity(model.page == .cuts && endPlusX == nil ? 1 : 0)
                    .allowsHitTesting(model.page == .cuts && endPlusX == nil)
                    .accessibilityHidden(model.page != .cuts || endPlusX != nil)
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
            Button(tr("Record or generate narration", "직접 녹음·AI 내레이션")) { addFlow { model.pause(); ui.sheet = .speechStudio } }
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
        let x = model.geometry.x(forSeconds: model.baseTimelineDuration.seconds) + 2
        return x >= 0 && x + 52 <= model.viewportWidth ? x : nil
    }

    /// Where the + sits: level with the picture track (under the ruler and the helper rows the timeline keeps space for).
    private var addTileTop: CGFloat {
        let metrics = arrangement == .phone ? BKMetrics.compact : BKMetrics.regular
        return TimelineView.rulerHeight + TimelineView.bowTieRowHeight + TimelineView.speedLaneHeight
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

    // History belongs to the whole project and stays reachable when the tool strip scrolls.
    private var editorModeBar: some View {
        HStack(spacing: 0) {
            if clipTools || ui.mediaMenu {
                BKBackTool { if clipTools { leaveClipTools() } else { ui.mediaMenu = false } }.frame(width: 44, height: 44)
            }
            // The edge dial leaves room for Back, Tools and both history actions on a narrow phone.
            if !ui.mediaMenu {
                BKToolItem(systemImage: "square.grid.2x2", title: tr("Tools", "도구"),
                           iconOnly: true, accessibilityID: "toolDirectory", action: { model.pause(); directoryOpen = true })
                    .frame(width: 44)
            }
            Spacer(minLength: 4)
            BKToolItem(systemImage: "arrow.uturn.backward", title: tr("Undo", "되돌리기"),
                       isEnabled: model.canUndo, iconOnly: true,
                       onDisabledTap: { model.flash(EditorGuide.Why.nothingToUndo) }, action: model.undo)
            BKToolItem(systemImage: "arrow.uturn.forward", title: tr("Redo", "다시 실행"),
                       isEnabled: model.canRedo, iconOnly: true,
                       onDisabledTap: { model.flash(EditorGuide.Why.nothingToRedo) }, action: model.redo)
        }
        .padding(.horizontal, windowSize.width >= 364 ? 12 : 4)
        .background(EditorInk.dock)
    }

    /// A page owns its main row. A selected item exposes its own tools until deselected.
    private var toolbar: some View {
        let context = toolbox.context
        let items = toolbox.tools(for: context)
        let removed = model.page == .cuts && model.targetCut?.isDeleted == true
        return BKScrollingToolRow(row: model.page.rawValue + context.rawValue + (removed ? "-removed" : ""), count: items.count) { cell in
            // the rows themselves are data: `EditorToolbox.tools(for:)`
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                tool(item.symbol, item.title, disabled: item.disabled, why: item.why, label: item.label, id: item.accessibilityID, action: item.action)
                    .frame(width: cell)
            }
        }
        // Frame stepping (VoiceOver adjusts the timeline by one frame) and fit-to-width have no buttons any more.
        .accessibilityAction(named: tr("Fit timeline", "타임라인 맞춤")) { model.fit(width: max(viewportWidth - 64, 100)) }
        // picking a piece on the timeline leaves the media submenu behind: back from the piece is the main row
        .onChange(of: clipTools) { _, on in if on { ui.mediaMenu = false } }
    }

    private static func progressTitle(_ p: EditorModel.AddProgress) -> String {
        switch p.phase {
        case .reading: tr("Reading videos", "영상 읽는 중")
        case .checking: tr("Checking video formats", "영상 형식 확인 중")
        case .frames: tr("Finding frames", "프레임 찾는 중")
        case .preview: tr("Preparing preview", "미리보기 준비 중")
        }
    }

    /// "Downloading from iCloud 40%" while a video comes down; nil when it is already on the device.
    static func progressDetail(_ p: EditorModel.AddProgress) -> String? {
        guard let f = p.download, f < 1 else { return p.total > 1 ? tr("Video \(min(p.done + 1, p.total)) of \(p.total)", "\(p.total)개 중 \(min(p.done + 1, p.total))번째") : nil }
        let percent = Int((f * 100).rounded())
        return tr("Downloading from iCloud \(percent)%", "iCloud에서 내려받는 중 \(percent)%")
    }

    private func trySamples() {
        guard !addingSamples, model.sourceRail.clips.isEmpty else { return }
        addingSamples = true
        model.addProgress = .init(done: 0, total: SampleVideos.numbers.count, download: nil)
        model.addTask = Task {
            defer { addingSamples = false; model.addProgress = nil }
            do {
                var clips: [(ClipRef, AVURLAsset)] = []
                for n in SampleVideos.numbers {
                    try Task.checkCancellation()
                    clips.append(try await SampleVideos.clip(n))
                    model.addProgress?.done = n
                }
                guard model.sourceRail.clips.isEmpty, try await model.insertPrepared(clips, atEnd: false),
                      let first = model.project.cuts.first else { return }
                model.time = model.snapped(CMTime(seconds: first.timelineDuration.seconds / 2, preferredTimescale: 600))
                model.seekFull(model.time)
                lesson = 1
            } catch is CancellationError {
                return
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
                   onDisabledTap: why.map { text in { model.flash(text) } }, action: {
                       // Freeze the target only when a tool is actually invoked.
                       model.pause()
                       action()
                   })
            .padding(.horizontal, 4)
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
        case .speechStudio, .stickers, .removedScenes, .reviewDeleted, .cameraInfo, .placeCard, .addClips, .addClipsAtEnd, .addOverlay, .addVideoSound, .framing, .help: return false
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
        return directoryOpen || ui.pagePanel != nil || model.showStartCanvas || model.showOutputOptions || model.exportStage != .idle || ui.filePick != nil
            || ui.showImagePicker || confirmRevert || confirmDiscard
    }

    /// The shortcuts call what the buttons call; nothing here edits on its own.
    var keyActions: EditorKeyActions {
        let model = model, ui = ui, undoManager = undoManager
        let ready = model.loadState == .ready && !model.sourceRail.clips.isEmpty
        let free = ready && !isCovered && !showFullScreen
        let typing = isTyping
        return EditorKeyActions(
            canPlay: ready && !isCovered && !typing,
            canStep: ready && !isCovered && !typing,
            canEdit: free && !typing && (model.page == .cuts || model.selectedLayer != nil),
            canUndo: typing ? (undoManager?.canUndo ?? false) : (free && model.canUndo),
            canRedo: typing ? (undoManager?.canRedo ?? false) : (free && model.canRedo),
            canDuplicate: free && !typing && model.page == .cuts && model.canDuplicateTarget,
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
