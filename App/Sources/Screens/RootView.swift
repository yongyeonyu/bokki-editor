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
    @Environment(ProStore.self) private var pro
    @State private var paywall: ProStore.Feature?

    @State private var launch: EditorLaunch?
    @State private var showAlbum = CommandLine.arguments.contains("-albums")
    @State private var showProjects = CommandLine.arguments.contains("-projects")
    @State private var showSettings = CommandLine.arguments.contains("-settings")
    @State private var isSelecting = false
    @State private var selection: [String] = []
    @State private var busy = false
    @State private var startGeneration = 0
    @State private var alertMessage: String?
    @State private var pendingAsset: PHAsset?
    @State private var didAutoOpen = false
    @State private var didHomeOpen = false
    @State private var didCorpus = false

    var body: some View {
        Group {
            if library.hasAccess {
                Group {
                    if let item = launch {
                        // Home IS the editor: the picked video loads here, more videos join the same timeline.
                        EditorView(
                            model: EditorModel(project: item.project, isNew: item.isNew, library: library, store: store, prefetched: item.prefetched,
                                        exportOptions: { [settings, pro] in settings.exportOptions(pro: pro.hasAccess) },
                                        isPro: { [pro] in pro.hasAccess }),
                            library: library,
                            onAlbumStep: item.albumPaging ? { delta, assetID in albumStep(delta, from: assetID) } : nil
                        ) { launch = nil }
                        .id(item.id)
                    } else {
                        HomeView(onPick: { showAlbum = true }, onProjects: { showProjects = true }, onSettings: { showSettings = true }, onTrial: { paywall = .trialEnded })
                    }
                }
                    .fullScreenCover(isPresented: $showAlbum) { albumScreen }
                    .sheet(isPresented: $showProjects) {
                        ProjectsTab(library: library, store: store, onOpen: { project in
                            if pro.hasAccess { Task { await open(project: project) } } else { Task { await closePresented(); paywall = .trialEnded } }
                        }, onClose: { showProjects = false })
                    }
                    .sheet(isPresented: $showSettings) { SettingsView(library: library, onClose: { showSettings = false }) }
            } else {
                AccessView(library: library)
            }
        }
        .sheet(item: $paywall) { PaywallSheet(feature: $0) }
        .alert(tr("Can't start", "시작할 수 없습니다"), isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: { Text(alertMessage ?? "") }
        .task(id: library.revision) {
            let args = CommandLine.arguments
            #if DEBUG
            if args.contains("-recordslomo"), library.hasAccess, !didCorpus { didCorpus = true; await SlowMoRecorder().run(library: library); return }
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
            // The home screen shows the newest video, ready to edit (once per launch; Cancel returns to the empty home).
            if launch == nil, !didHomeOpen, library.hasAccess, pro.hasAccess, !showAlbum, !showProjects, !showSettings,
               !args.contains("-ui-test"), !args.contains("-open"), let newest = library.videos.firstObject {
                didHomeOpen = true
                await start(with: [newest])
                return
            }
            guard launch == nil, let i = args.firstIndex(of: "-open"), i + 1 < args.count, let n = Int(args[i + 1]),
                  library.hasAccess, n < library.videos.count, library.videos.count + min(n, 0) >= 0, !didAutoOpen else { return }
            didAutoOpen = true
            // a negative number counts from the newest video (-3 = third newest)
            await start(with: [library.videos.object(at: n < 0 ? library.videos.count + n : n)])
        }
        .overlay { if busy && !showAlbum { busyCard } }
    }

    /// The video library, as a full screen of its own with a Close button.
    private var albumScreen: some View {
        NavigationStack {
            AlbumGrid(library: library, store: store, isSelecting: isSelecting, selection: $selection) { asset in
                if store.isEdited(asset: asset.localIdentifier) { pendingAsset = asset } else { Task { await start(with: [asset]) } }
            }
            .navigationTitle(isSelecting ? tr("Select videos (\(selection.count))", "영상 선택 (\(selection.count))") : tr("Videos", "영상"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(tr("Close", "닫기")) { isSelecting = false; selection = []; showAlbum = false }.accessibilityIdentifier("closeAlbum")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting ? tr("Cancel", "취소") : tr("Select", "선택")) { isSelecting.toggle(); selection = [] }
                }
                if isSelecting {
                    ToolbarItem(placement: .bottomBar) {
                        Button(tr("Edit \(selection.count) selected", "선택한 영상 \(selection.count)개로 편집 시작")) {
                            let assets = selection.compactMap { library.asset(id: $0) }
                            Task { await start(with: assets) }
                        }
                        .disabled(selection.isEmpty)
                    }
                }
            }
            // the busy sheet and the "already edited" question must work from inside the album too
            .overlay { if busy { busyCard } }
            .confirmationDialog(tr("Already edited", "이미 편집한 영상입니다"), isPresented: Binding(get: { pendingAsset != nil }, set: { if !$0 { pendingAsset = nil } }), titleVisibility: .visible) {
                if let asset = pendingAsset, let latest = store.projects(containingAsset: asset.localIdentifier).first {
                    Button(tr("Continue editing (\(latest.name))", "이어서 편집 (\(latest.name))")) { Task { await open(project: latest) } }
                    Button(tr("Start over", "처음부터 새로 편집")) { Task { await start(with: [asset]) } }
                }
                Button(tr("Cancel", "취소"), role: .cancel) {}
            }
        }
    }

    private var busyCard: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(tr("Preparing the video…", "영상을 준비하는 중…")).font(.footnote).foregroundStyle(.secondary)
            // Loading from iCloud can take long; there must always be a way out.
            Button(tr("Cancel", "취소")) { startGeneration += 1; busy = false }.buttonStyle(.bordered)
        }
        .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    /// Closes the album / projects / settings so something else can be shown over the home screen.
    private func closePresented() async {
        guard showAlbum || showProjects || showSettings else { return }
        showAlbum = false; showProjects = false; showSettings = false
        isSelecting = false; selection = []
        try? await Task.sleep(nanoseconds: 450_000_000)
    }

    /// Opens the editor; first closes the album or the projects sheet so the editor can come up.
    private func open(project: EditProject, isNew: Bool = false, prefetched: [UUID: AVURLAsset] = [:], albumPaging: Bool = false) async {
        await closePresented()
        launch = EditorLaunch(project: project, isNew: isNew, prefetched: prefetched, albumPaging: albumPaging)
    }

    /// Swipe paging for a single video: opens the neighbouring album video (+1 = older). False at either end of the album.
    private func albumStep(_ delta: Int, from assetID: String) -> Bool {
        let videos = library.videos
        var current: Int?
        videos.enumerateObjects { asset, index, stop in if asset.localIdentifier == assetID { current = index; stop.pointee = true } }
        guard let current, (0..<videos.count).contains(current + delta) else { return false }
        let next = videos.object(at: current + delta)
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
        if !pro.hasAccess { await closePresented(); paywall = .trialEnded; return }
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
            let formatter = DateFormatter()
            formatter.locale = AppLanguage.current.locale
            formatter.dateFormat = AppLanguage.current == .ko ? "M월 d일 HH:mm 편집" : "'Edit' MMM d, h:mm a"
            var project = EditProject(name: formatter.string(from: Date()))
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

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.badge.checkmark").font(.system(size: 56)).foregroundStyle(Color.accentColor)
            Text(tr("Edit the videos in your library", "앨범의 영상을 편집합니다")).font(.title3).fontWeight(.semibold)
            Text(tr("Your originals stay untouched. Only edit data is saved in the app, and exporting adds a new video to your library.", "원본은 그대로 두고, 편집 정보만 앱에 저장해요. 내보내면 새 영상으로 앨범에 추가됩니다."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 36)
            if library.status == .denied || library.status == .restricted {
                Button(tr("Allow photo access in Settings", "설정에서 사진 접근 허용")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(tr("Allow photo access", "사진 접근 허용")) { Task { await library.requestAccess() } }.buttonStyle(.borderedProminent)
            }
        }
    }
}
