import BOKKICore
import SwiftUI
import UniformTypeIdentifiers

struct ProjectsTab: View {
    let library: PhotoLibrary
    let store: ProjectStore
    let onOpen: (EditProject) -> Void
    var onClose: (() -> Void)?
    @State private var cloud = CloudFolder()
    @Environment(ProStore.self) private var pro
    @State private var paywall: ProStore.Feature?
    @State private var exportingProject: EditProject?
    @State private var showImporter = false
    @State private var pendingImport: URL?
    @State private var relinkFolder: URL?
    @State private var showRelinkPicker = false
    @State private var importMessage: String?
    @State private var importing = false

    /// Imports the FINALiER project; when it links to videos outside the package, asks for those files and tries again with them.
    private func runImport(_ url: URL, files: [URL]) {
        importing = true
        Task {
            defer { importing = false }
            do {
                let (project, notes) = try await FinalierImporter.open(url, relinkFiles: files, library: library, store: store) { importMessage = $0 }
                importMessage = notes.joined(separator: " ")
                relinkFolder = nil
                onOpen(project)
            } catch let error as FinalierImporter.ImportError {
                importMessage = error.localizedDescription
                if case .needsFiles = error { relinkFolder = url; showRelinkPicker = true }
            } catch { importMessage = error.localizedDescription }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.projects.isEmpty {
                    ContentUnavailableView(tr("No projects yet", "편집한 프로젝트가 없습니다"), systemImage: "scissors",
                                           description: Text(tr("Pick a video in Albums to start editing. Your originals stay untouched in your library.", "앨범에서 영상을 골라 편집을 시작하면 여기에 저장돼요. 원본은 앨범에 그대로 남습니다.")))
                } else {
                    List {
                        ForEach(store.projects) { project in
                            Button { onOpen(project) } label: { ProjectRow(library: library, project: project) }
                                .tint(.primary)
                                .contextMenu {
                                    Button { if pro.hasAccess { exportingProject = project } else { paywall = .finalier } } label: { Label(tr("Export as FINALiER project", "FINALiER 프로젝트로 내보내기"), systemImage: "square.and.arrow.up") }
                                }
                                .swipeActions(edge: .leading) {
                                    Button { if pro.hasAccess { exportingProject = project } else { paywall = .finalier } } label: { Label("FINALiER", systemImage: "square.and.arrow.up") }.tint(.blue)
                                }
                        }
                        .onDelete { offsets in offsets.map { store.projects[$0].id }.forEach(store.delete) }
                    }
                    .listStyle(.plain)
                }
            }
            .safeAreaInset(edge: .bottom) {
                switch cloud.state {
                case .idle: EmptyView()
                case .working(let text): HStack { ProgressView(); Text(text).font(.footnote) }.padding().frame(maxWidth: .infinity).background(.bar)
                case .done(let text): Text(text).font(.footnote).foregroundStyle(.green).padding().frame(maxWidth: .infinity).background(.bar).onTapGesture { cloud.clearMessage() }
                case .failed(let text): Text(text).font(.footnote).foregroundStyle(.red).padding().frame(maxWidth: .infinity).background(.bar).onTapGesture { cloud.clearMessage() }
                }
            }
            .confirmationDialog(tr("Export this project for FINALiER?", "이 프로젝트를 FINALiER용으로 내보낼까요?"),
                                isPresented: Binding(get: { exportingProject != nil }, set: { if !$0 { exportingProject = nil } }), titleVisibility: .visible) {
                Button(tr("Export", "내보내기")) { if let project = exportingProject { Task { await cloud.exportFinalier(of: project, library: library) } } }
                Button(tr("Cancel", "취소"), role: .cancel) {}
            } message: {
                Text(tr("Saves a .finalier package with the kept cuts and a copy of the videos to iCloud Drive › BOKKI Editor › Projects. Speed, volume and dissolves are not included.", "남긴 컷과 사용한 영상 사본을 담은 .finalier 패키지를 iCloud Drive › BOKKI Editor › Projects에 저장합니다. 속도·볼륨·디졸브는 포함되지 않습니다."))
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder, .package, UTType(filenameExtension: "finalier") ?? .folder]) { result in
                if case .success(let url) = result { pendingImport = url }
            }
            .confirmationDialog(tr("Open this FINALiER project?", "이 FINALiER 프로젝트를 열까요?"),
                                isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }), titleVisibility: .visible) {
                Button(tr("Open and add videos to Photos", "열고 영상을 앨범에 추가")) {
                    if let url = pendingImport { runImport(url, files: []) }
                }
                Button(tr("Cancel", "취소"), role: .cancel) {}
            } message: {
                Text(tr("The videos inside the project are added to your photo library as new items so they can be edited. The project file is not changed.", "프로젝트 안의 영상이 편집할 수 있도록 사진 앨범에 새 항목으로 추가됩니다. 프로젝트 파일은 바뀌지 않습니다."))
            }
            .fileImporter(isPresented: $showRelinkPicker, allowedContentTypes: [.movie, .video, .audiovisualContent], allowsMultipleSelection: true) { result in
                guard case .success(let files) = result, let folder = relinkFolder else { return }
                runImport(folder, files: files)
            }
            .overlay(alignment: .top) {
                if let importMessage {
                    HStack(spacing: 8) { if importing { ProgressView() }; Text(importMessage).font(.footnote) }
                        .padding(10).background(.ultraThinMaterial, in: Capsule()).padding(.top, 8)
                        .onTapGesture { if !importing { self.importMessage = nil } }
                }
            }
            .sheet(item: $paywall) { PaywallSheet(feature: $0) }
            .navigationTitle(tr("Projects", "프로젝트"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { if pro.hasAccess { showImporter = true } else { paywall = .finalier } } label: { Label(tr("Open FINALiER project", "FINALiER 프로젝트 열기"), systemImage: "square.and.arrow.down") }
                        .disabled(importing)
                        .accessibilityIdentifier("openFinalier")
                }
                if let onClose { ToolbarItem(placement: .topBarLeading) { Button(tr("Close", "닫기"), action: onClose).accessibilityIdentifier("closeProjects") } }
            }
        }
    }
}

struct ProjectRow: View {
    let library: PhotoLibrary
    let project: EditProject
    @State private var image: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            Color(.secondarySystemFill).frame(width: 56, height: 56)
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(RootView.displayName(of: project)).fontWeight(.medium).lineLimit(1)
                let deleted = project.cuts.filter(\.isDeleted).count
                let n = project.clips.count, c = project.cuts.count
                Text(tr("\(n) video\(n == 1 ? "" : "s") · \(c) cut\(c == 1 ? "" : "s")" + (deleted > 0 ? " (\(deleted) deleted)" : "") + " · \(formatDuration(project.keptDuration.seconds))",
                        "영상 \(n)개 · 컷 \(c)개" + (deleted > 0 ? " (삭제 \(deleted))" : "") + " · \(formatDuration(project.keptDuration.seconds))"))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(project.modifiedAt, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.tertiary)
                    if project.lastExport != nil {
                        Label(tr("Exported", "내보냄"), systemImage: "checkmark.seal").font(.caption2).foregroundStyle(.green)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .task(id: project.id) {
            if let id = project.clips.first?.assetIdentifier, let asset = library.asset(id: id) { image = await library.thumbnail(for: asset, side: 160) }
        }
    }
}
