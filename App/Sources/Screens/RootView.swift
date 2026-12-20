import AVFoundation
import BOKKICore
import Photos
import SwiftUI

struct EditorLaunch: Identifiable {
    let id = UUID()
    var project: EditProject
    var isNew: Bool
    var prefetched: [UUID: AVURLAsset] = [:]
    /// A single video edited from the home screen: swiping the preview pages through the album instead of the timeline.
    var albumPaging = false
}

struct RootView: View {
    let library: PhotoLibrary
    let store: ProjectStore
    @Environment(AppSettings.self) private var settings

    @Environment(\.scenePhase) private var phase
    @State private var incoming = IncomingMovies()
    @State private var launch: EditorLaunch?
    /// The editor the app starts in (and returns to when an edit is closed): no videos yet, the + adds them.
    @State private var emptyLaunch = EditorLaunch(project: RootView.newProject(), isNew: true)
    @State private var shapes: ShapeCache
    // kept here so the grouping, filter and place names survive opening and closing the editor
    @State private var group: GroupMode = .none
    @State private var filter: VideoFilter = .all
    @State private var places = PlaceNames()
    @State private var tab: String?
    @State private var visibleOrder: [String] = []

    init(library: PhotoLibrary, store: ProjectStore) {
        self.library = library
        self.store = store
        _shapes = State(initialValue: ShapeCache(library: library))
    }
    @State private var showProjects = CommandLine.arguments.contains("-projects")
    @State private var showSettings = CommandLine.arguments.contains("-settings")
    @State private var byoaSettingsRequest = 0
    @State private var isSelecting = false
    @State private var selection: [String] = []
    @State private var busy = false
    @State private var startGeneration = 0
    @State private var alertMessage: String?
    @State private var didAutoOpen = false
    @State private var didRestore = false
    @State private var didCorpus = false
    @State private var offerCrashLogs = false

    var body: some View {
        Group {
            // The bundled lesson and locally stored media work before Photos authorization.
            Group {
                // The app starts in the editor: empty, with a + that opens the album. Picked videos load in place and more
                // videos join the same timeline.
                let item = launch ?? emptyLaunch
                EditorView(
                    model: EditorModel(project: item.project, isNew: item.isNew, library: library, store: store, prefetched: item.prefetched,
                                exportOptions: { [settings] in settings.exportOptions() }),
                    library: library, incoming: incoming, creator: store.creator,
                    canReceive: !showSettings && !showProjects && !busy && !offerCrashLogs && alertMessage == nil,
                    onAlbumStep: item.albumPaging ? { delta, assetID in albumStep(delta, from: assetID) } : nil,
                    onProjects: { showProjects = true },
                    onSettings: { showSettings = true },
                    // autosaved edits come back here: the newest first, the one being opened left out
                    recentProjects: Array(store.projects.filter { !$0.clips.isEmpty && $0.id != item.project.id }.prefix(8)),
                    onOpenProject: { project in Task { await open(project: project) } },
                    picker: { exclude, purpose, add, close in
                        AnyView(HomeView(library: library, store: store, isSelecting: $isSelecting, selection: $selection,
                                         onOpen: { asset in add([asset]); isSelecting = false; selection = []; close() },
                                         onMerge: { assets in add(assets); isSelecting = false; selection = []; close() },
                                         onProjects: {}, onSettings: {}, shapes: shapes,
                                         group: $group, filter: $filter, places: places, tab: $tab, visibleOrder: $visibleOrder,
                                         addMode: true, purpose: purpose, excluded: exclude,
                                         onClose: { isSelecting = false; selection = []; close() }))
                    }
                ) { resetEditor() }
                .id(item.id)
            }
                .sheet(isPresented: $showProjects) {
                    ProjectsTab(library: library, store: store, onOpen: { project in
                        Task { await open(project: project) }
                    }, onClose: { showProjects = false },
                       openProjectID: (launch ?? emptyLaunch).project.id, onDeletedOpen: { resetEditor() })
                }
                .sheet(isPresented: $showSettings, onDismiss: { byoaSettingsRequest = 0 }) {
                    SettingsView(library: library, onClose: { showSettings = false }, openAgentRequest: byoaSettingsRequest)
                }
        }
        .onOpenURL { url in
            if url.scheme == "bokki-byoa-editor" {
                guard url.absoluteString == "bokki-byoa-editor://connect" else { return }
                byoaSettingsRequest += 1
                showSettings = true
                return
            }
            if CreatorProject.linkedID(url) != nil || (url.isFileURL && url.pathExtension.lowercased() == "bokkicreator") {
                Task { await store.creator.receive(url, store: store, library: library) }
            } else { incoming.receive(url) }
        }
        .onChange(of: launch?.project.id, initial: true) { _, id in store.creator.activeID = id }
        .task(id: phase) {
            guard phase == .active, store.creator.connected else { return }
            // Let the initial restore register its active project first.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await store.creator.refresh(store: store, library: library)
        }
        .alert(tr("Can't start", "시작할 수 없습니다"), isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: { Text(alertMessage ?? "") }
        .alert(tr("Copy the crash logs?", "비정상 종료 로그를 복사할까요?"), isPresented: $offerCrashLogs) {
            Button(tr("Copy", "복사")) { Task { await CloudFolder().uploadLogs() } }
            Button(tr("Not Now", "나중에"), role: .cancel) {}
        } message: {
            Text(tr("The app ended unexpectedly last time. Copy its logs and edit projects to the BOKKI Editor folder in your iCloud Drive? Videos are not included.",
                    "지난번에 앱이 비정상 종료됐습니다. 로그와 편집 프로젝트를 iCloud Drive의 BOKKI Editor 폴더에 복사할까요? 영상은 포함되지 않습니다."))
        }
        .task {
            // after a crash the log (with the call stack and the projects) can go to iCloud Drive, but only if the person agrees.
            // Not in UI tests: XCUITest ends the app by killing it, so every run looks like a crash to the next one.
            guard AppLog.shared.previousSessionCrashed, !CommandLine.arguments.contains("-ui-test"),
                  FileManager.default.ubiquityIdentityToken != nil else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            offerCrashLogs = true
        }
        .task(id: library.revision) {
            let args = CommandLine.arguments
            #if DEBUG
            #if targetEnvironment(simulator)
            if args.contains("-ui-test"), args.contains("-creator-fixture"), !didRestore {
                didRestore = true
                await store.creator.openSample(store: store, library: library)
                return
            }
            #endif
            if args.contains("-ui-test"), args.contains("-incoming-sample"), !didRestore,
               let url = SampleVideos.url(for: "bokki-sample:v1:1") {
                incoming.receive(url)
                incoming.receive(url)
            }
            // `-add-video <name>`: puts Documents/<name> (copied there with devicectl) into Photos as a new video, so a
            // device check can open a known test clip with `-open 0` on the next launch. Adds, never replaces.
            if let i = args.firstIndex(of: "-add-video"), i + 1 < args.count, library.hasAccess, !didCorpus {
                didCorpus = true
                let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(args[i + 1])
                do {
                    let id = try await library.saveVideo(at: file, like: nil)
                    AppLog.shared.log("add-video: \(file.lastPathComponent) saved as \(id)")
                } catch {
                    AppLog.shared.log("add-video: \(file.lastPathComponent) failed: \(error.localizedDescription)")
                }
                return
            }
            if let i = args.firstIndex(of: "-srccheck"), i + 2 < args.count, let rate = Double(args[i + 2]), !didCorpus {
                didCorpus = true; await SampleRateCheck.run(name: args[i + 1], rate: rate); return
            }
            // `-remove-video <id> [<id> …]`: deletes test clips that `-add-video` put in, by their local identifiers
            // (logged as "saved as …"). iOS asks on the phone first; the items go to Recently Deleted.
            if let i = args.firstIndex(of: "-remove-video"), i + 1 < args.count, library.hasAccess, !didCorpus {
                didCorpus = true
                let ids = Array(args[(i + 1)...].prefix { !$0.hasPrefix("-") })
                let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
                do {
                    try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(found) }
                    AppLog.shared.log("remove-video: \(found.count) of \(ids.count) removed")
                } catch {
                    AppLog.shared.log("remove-video: failed: \(error.localizedDescription)")
                }
                return
            }
            if args.contains("-mixcheck"), !didCorpus { didCorpus = true; await MixCheck.run(library: library); return }
            if args.contains("-recordslomo"), library.hasAccess, !didCorpus { didCorpus = true; await SlowMoRecorder().run(library: library); return }
            if args.contains("-corpus-timelapse"), library.hasAccess, !didCorpus {
                didCorpus = true
                await CorpusRunner.run(library: library, maxClips: 3, maxSeconds: 3600, timelapseOnly: true)
                return
            }
            if args.contains("-corpus-slowmo"), library.hasAccess, !didCorpus {
                didCorpus = true
                await CorpusRunner.run(library: library, maxClips: 10, maxSeconds: 600, slowMotionOnly: true)
                return
            }
            if args.contains("-recordformats"), library.hasAccess, !didCorpus {
                didCorpus = true
                let started = Date()
                await FormatRecorder().run(library: library)
                try? await Task.sleep(nanoseconds: 2_000_000_000)          // let the library list the new videos
                library.reload()
                await CorpusRunner.run(library: library, maxClips: 120, maxSeconds: 20, since: started.addingTimeInterval(-1))
                return
            }
            #endif
            if args.contains("-slomotest"), library.hasAccess, !didCorpus { didCorpus = true; await VerifyRunner.slowMoTest(library: library); return }
            if args.contains("-makeslomo"), library.hasAccess, !didCorpus { didCorpus = true; await VerifyRunner.makeSlowMo(library: library); return }
            if args.contains("-verifyrun"), !didCorpus { didCorpus = true; await VerifyRunner.run(library: library, saveClips: args.contains("-verifysave")); return }
            if args.contains("-corpus"), library.hasAccess, !didCorpus { didCorpus = true; await CorpusRunner.run(library: library); return }
            // `-openslomo`: the 240 fps test movie (high frame rate asset, 1280 wide)
            if launch == nil, args.contains("-openslomo"), library.hasAccess, !didAutoOpen {
                var match: PHAsset?
                library.videos.enumerateObjects { a, _, _ in if a.mediaSubtypes.contains(.videoHighFrameRate), a.pixelWidth == 1280 { match = a } }
                if let match { didAutoOpen = true; await start(with: [match]) }
                return
            }
            // `-openverify k`: the k-th test clip made by -verifysave (1280x720, 12 s, oldest first)
            if launch == nil, let i = args.firstIndex(of: "-openverify"), i + 1 < args.count, let k = Int(args[i + 1]), library.hasAccess, !didAutoOpen {
                var matches: [PHAsset] = []
                library.videos.enumerateObjects { a, _, _ in if a.pixelWidth == 1280, a.pixelHeight == 720, abs(a.duration - 12) < 0.2 { matches.append(a) } }
                matches.sort { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
                if k < matches.count { didAutoOpen = true; await start(with: [matches[k]]) }
                return
            }
            // A permission grant, save or Photos change can refresh the library during a live edit.
            // Only the initial pass may replace the editor with a previously saved project.
            let firstLaunch = !didRestore
            didRestore = true
            if launch == nil, firstLaunch, !args.contains("-ui-test"), !args.contains("-open"), !args.contains("-project"), !args.contains("-demo"),
               !args.contains("-settings"), !args.contains("-projects"),   // those launches show a sheet, which opening an edit would close
               let text = UserDefaults.standard.string(forKey: EditorModel.restoreKey), let id = UUID(uuidString: text),
               let project = store.projects.first(where: { $0.id == id }), !project.clips.isEmpty,
               library.hasAccess || project.clips.allSatisfy({ $0.editorFile != nil }) {
                if AppLog.shared.previousSessionCrashed {
                    // the last run ended unexpectedly: don't reopen the edit automatically (it is still in Projects)
                    AppLog.shared.log("restore skipped: previous session ended unexpectedly; project \(project.clips.count) clips stays in Projects")
                    UserDefaults.standard.removeObject(forKey: EditorModel.restoreKey)
                } else {
                    AppLog.shared.crumb("restore: opening the last edit (\(project.clips.count) clips)")
                    await open(project: project)
                    return
                }
            }
            // `-project <UUID>`: opens that saved edit (for export timing runs)
            if launch == nil, let i = args.firstIndex(of: "-project"), i + 1 < args.count, let id = UUID(uuidString: args[i + 1]),
               library.hasAccess, !didAutoOpen, let project = store.projects.first(where: { $0.id == id }) {
                didAutoOpen = true
                await open(project: project)
                return
            }
            guard launch == nil, let i = args.firstIndex(of: "-open"), i + 1 < args.count, let n = Int(args[i + 1]),
                  library.hasAccess, !didAutoOpen else { return }
            var videos: [PHAsset] = []
            library.videos.enumerateObjects { a, _, _ in videos.append(a) }
            // UI tests always open the same film, `Tests/Fixtures/clips/ui-film.mov` (the six samples as one 30 s video at
            // a steady 24 fps), when it is in the library. "The N-th newest video" was whatever the last export test had
            // saved, and on the simulator each save has fewer frames (35 s with 121 pictures), so the timelapse test
            // failed now and then (test.md 2-9, 2026-11-29). Without the film the app's own saves are still skipped.
            if args.contains("-ui-test") {
                func name(_ a: PHAsset) -> String { PHAssetResource.assetResources(for: a).first?.originalFilename ?? "" }
                let films = videos.filter { name($0) == "ui-film.mov" }
                if !films.isEmpty { videos = films } else { videos.removeAll { name($0).hasPrefix("export-") } }
                if n >= videos.count { AppLog.shared.log("-open \(n): only \(videos.count) videos for UI tests") }
            }
            guard n < videos.count, videos.count + min(n, 0) >= 0 else { return }
            didAutoOpen = true
            // a negative number counts from the end of the list (-3 = third from the end)
            await start(with: [videos[n < 0 ? videos.count + n : n]])
        }
        .overlay {
            if busy {
                // the screen behind waits for the video; only the card's Cancel answers
                ZStack { BKColor.scrim.ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}; busyCard }
            }
        }
        .onAppear { EditorAnalytics.appOpened() }
        .analyticsScreen(.home)
    }

    /// A new, empty project named after the time (the editor the app starts in).
    static func newProject() -> EditProject {
        let now = Date()
        return EditProject(name: autoName(for: now), now: now)
    }

    /// "10월 20일 오후 9:00 편집" / "Edit Oct 20, 9:00 PM", in the app's language.
    static func autoName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.dateFormat = AppLanguage.current == .ko ? "M월 d일 a h:mm 편집" : "'Edit' MMM d, h:mm a"
        return formatter.string(from: date)
    }

    /// The name on a small card (the start screen's recent projects): an automatic name is only its date and time, since
    /// "Edit" on every card pushed the time, the part that tells them apart, off the card's edge.
    static func cardName(of project: EditProject) -> String {
        let full = displayName(of: project)
        guard full == autoName(for: project.createdAt) else { return full }
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.dateFormat = AppLanguage.current == .ko ? "M월 d일 a h:mm" : "MMM d, h:mm a"
        return formatter.string(from: project.createdAt)
    }

    /// The name to show: a name the app made itself follows the current language (and the Korean date style), whatever
    /// language it was made in; a name the person typed is shown as it is.
    static func displayName(of project: EditProject) -> String {
        let n = project.name
        // "… copy" is a name too (a duplicated project keeps the date of its original in it)
        let isCopy = n.hasSuffix(" copy") || n.hasSuffix(" 사본")
        let isAuto = !isCopy && ((n.hasPrefix("Edit ") && n.contains(",")) || (n.hasSuffix(" 편집") && n.contains("월")))
        return isAuto ? autoName(for: project.createdAt) : n
    }

    /// Closing an edit returns to the empty editor.
    private func resetEditor() {
        UserDefaults.standard.removeObject(forKey: EditorModel.restoreKey)
        launch = nil
        emptyLaunch = EditorLaunch(project: RootView.newProject(), isNew: true)
        isSelecting = false; selection = []
    }

    /// Opens one video for editing. A video edited before opens where it was left; there is nothing to ask
    /// (Undo can take it back to the original).
    private func openVideo(_ asset: PHAsset) {
        if let latest = store.projects(containingAsset: asset.localIdentifier).first(where: { $0.clips.count == 1 }) {
            Task { await open(project: latest, albumPaging: true) }
        } else {
            Task { await start(with: [asset]) }
        }
    }

    private var busyCard: some View {
        // Loading from iCloud can take long; there must always be a way out.
        BKProgressCard(title: tr("Preparing the video…", "영상을 준비하는 중…"),
                       cancelTitle: tr("Cancel", "취소"),
                       onCancel: { startGeneration += 1; busy = false })
    }

    /// Closes the album / projects / settings so something else can be shown over the home screen.
    private func closePresented() async {
        guard showProjects || showSettings else { return }
        showProjects = false; showSettings = false
        isSelecting = false; selection = []
        try? await Task.sleep(nanoseconds: 450_000_000)
    }

    /// Opens the editor; first closes the album or the projects sheet so the editor can come up.
    private func open(project: EditProject, isNew: Bool = false, prefetched: [UUID: AVURLAsset] = [:], albumPaging: Bool = false) async {
        if !library.hasAccess && project.clips.contains(where: { $0.editorFile == nil }) {
            await library.requestAccess()
            guard library.hasAccess else {
                await closePresented()
                alertMessage = tr("This project uses videos in Photos. Allow access in Settings to reopen it.",
                                  "이 프로젝트에는 사진 앱의 영상이 있어요. 다시 열려면 설정에서 사진 접근을 허용해 주세요.")
                return
            }
        }
        await closePresented()
        isSelecting = false; selection = []          // the home grid starts clean when the editor is closed again
        launch = EditorLaunch(project: project, isNew: isNew, prefetched: prefetched, albumPaging: albumPaging)
        EditorAnalytics.feature("project", isNew ? "new" : "open", ["value_bucket": UsageEvents.countBucket(project.clips.count)])
    }

    /// Swipe paging for a single video: opens the neighbouring album video (+1 = older). False at either end of the album.
    private func albumStep(_ delta: Int, from assetID: String) -> Bool {
        // the order the home grid showed (its filter, grouping and tab); the whole library when that is unknown
        var order = visibleOrder
        if order.isEmpty || !order.contains(assetID) {
            let videos = library.videos
            order = (0..<videos.count).map { videos.object(at: $0).localIdentifier }
        }
        guard let current = order.firstIndex(of: assetID), order.indices.contains(current + delta), let next = library.asset(id: order[current + delta]) else { return false }
        Task {
            if let existing = store.projects(containingAsset: next.localIdentifier).first(where: { $0.clips.count == 1 }) {
                await open(project: existing, albumPaging: true)
            } else {
                await start(with: [next])
            }
        }
        return true
    }

    private func start(with assets: [PHAsset]) async {
        startGeneration += 1
        let generation = startGeneration
        busy = true
        defer { if generation == startGeneration { busy = false } }
        do {
            var clips: [(ClipRef, AVURLAsset)] = []
            for asset in assets { clips.append(try await library.makeClip(for: asset)) }
            guard generation == startGeneration else { return }   // cancelled while loading
            if clips.count > 1 {
                let join = try await JoinCheck.evaluate(clips.map { $0.1.url })
                guard join.refused.isEmpty else { throw PhotoError.unsupported(JoinCheck.refusedMessage + join.refused.joined(separator: "\n")) }
            }
            var project = RootView.newProject()
            var prefetched: [UUID: AVURLAsset] = [:]
            for (clip, video) in clips { project.addClip(clip); prefetched[clip.id] = video }
            await open(project: project, isNew: true, prefetched: prefetched, albumPaging: assets.count == 1)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}

struct AccessView: View {
    let library: PhotoLibrary

    private var denied: Bool { library.status == .denied || library.status == .restricted }

    var body: some View {
        BKEmptyState(
            systemImage: "photo.badge.checkmark",
            title: tr("Edit the videos in your library", "앨범의 영상을 편집합니다"),
            message: tr("Your originals stay untouched. Only edit data is saved in the app, and exporting adds a new video to your library.",
                        "원본은 그대로 두고, 편집 정보만 앱에 저장해요. 내보내면 새 영상으로 앨범에 추가됩니다."),
            actionTitle: denied ? tr("Allow photo access in Settings", "설정에서 사진 접근 허용") : tr("Allow photo access", "사진 접근 허용"),
            action: {
                if denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } else {
                    Task { await library.requestAccess() }
                }
            }
        )
    }
}

extension PHAsset: @retroactive Identifiable {
    public var id: String { localIdentifier }
}
