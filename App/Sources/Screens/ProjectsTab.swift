import BOKKICore
import SwiftUI
import UniformTypeIdentifiers

struct ProjectsTab: View {
    let library: PhotoLibrary
    let store: ProjectStore
    let onOpen: (EditProject) -> Void
    var onClose: (() -> Void)?
    /// The project open in the editor; deleting it closes the editor to the empty first screen.
    var openProjectID: UUID? = nil
    var onDeletedOpen: (() -> Void)? = nil
    @State private var cloud = CloudFolder()
    @State private var exportingProject: EditProject?
    @State private var showImporter = false
    @State private var pendingImport: URL?
    @State private var relinkFolder: URL?
    @State private var showRelinkPicker = false
    @State private var importMessage: String?
    @State private var importing = false
    /// The project being renamed and the name typed so far.
    @State private var renaming: EditProject?
    @State private var renameText = ""
    @State private var showRename = false
    /// The project the user asked to delete; it goes only after they confirm (there is no undo for a deleted project).
    @State private var deleting: EditProject?
    @State private var deleteTitle = ""
    /// Asks before deleting `project`; the title is set here and kept while the dialog closes.
    private func askToDelete(_ project: EditProject) {
        let name = RootView.displayName(of: project)
        deleteTitle = tr("Delete \"\(name)\"?", "\"\(name)\" 프로젝트를 삭제할까요?")
        deleting = project
    }

    /// A copy of a project under a new id, named "… copy": try something on the copy and keep the first edit.
    private func duplicate(_ project: EditProject) {
        var copy = project
        copy.id = UUID()
        copy.name = RootView.displayName(of: project) + tr(" copy", " 사본")
        copy.touchNow()
        store.save(copy)
    }

    private func delete(_ project: EditProject) {
        store.delete(project.id)
        if project.id == openProjectID { onDeletedOpen?() }
    }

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
                                           description: Text(tr("Projects you edit are kept here. Your originals stay untouched in your library.", "편집한 프로젝트가 여기에 저장돼요. 원본은 앨범에 그대로 남습니다.")))
                } else {
                    List {
                        ForEach(store.projects) { project in
                            Button { onOpen(project) } label: { ProjectRow(library: library, project: project) }
                                .tint(.primary)
                                .accessibilityIdentifier("project-\(project.id.uuidString)")
                                .contextMenu {
                                    // the open project is renamed in the editor (its ⋯ menu): the editor saves over the file
                                    if project.id != openProjectID {
                                        Button { renameText = RootView.displayName(of: project); renaming = project; showRename = true } label: { Label(tr("Rename", "이름 바꾸기"), systemImage: "pencil") }
                                    }
                                    Button { duplicate(project) } label: { Label(tr("Duplicate", "복제"), systemImage: "plus.square.on.square") }
                                    Button { exportingProject = project } label: { Label(tr("Export as FINALiER project", "FINALiER 프로젝트로 내보내기"), systemImage: "square.and.arrow.up") }
                                    Divider()
                                    Button(role: .destructive) { askToDelete(project) } label: { Label(tr("Delete", "삭제"), systemImage: "trash") }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button { askToDelete(project) } label: { Label(tr("Delete", "삭제"), systemImage: "trash") }.tint(.red)
                                }
                                .swipeActions(edge: .leading) {
                                    Button { exportingProject = project } label: { Label("FINALiER", systemImage: "square.and.arrow.up") }.tint(.blue)
                                }
                        }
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
            // the title is kept while the dialog closes (`deleteTitle`): built from `deleting` it read 'Delete ""?' as it went
            .confirmationDialog(deleteTitle, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button(tr("Delete project", "프로젝트 삭제"), role: .destructive) { if let project = deleting { delete(project) }; deleting = nil }
                Button(tr("Cancel", "취소"), role: .cancel) { deleting = nil }
            } message: {
                Text(tr("The edit is removed and cannot be brought back. Your original videos stay in Photos.", "편집 내용이 지워지며 되돌릴 수 없습니다. 원본 영상은 사진 앱에 그대로 남습니다."))
            }
            // the alert closes before the button's action runs, so `renaming` is not cleared by the closing itself
            .alert(tr("Rename project", "프로젝트 이름 바꾸기"), isPresented: $showRename) {
                TextField(tr("Name", "이름"), text: $renameText)
                Button(tr("Cancel", "취소"), role: .cancel) { renaming = nil }
                Button(tr("Save", "저장")) {
                    let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if var project = renaming, !name.isEmpty { project.name = name; store.save(project) }
                    renaming = nil
                }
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
            .navigationTitle(tr("Projects", "프로젝트"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImporter = true } label: { Label(tr("Open FINALiER project", "FINALiER 프로젝트 열기"), systemImage: "square.and.arrow.down") }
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
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false) } }
                .clipShape(RoundedRectangle(cornerRadius: BKRadius.md))
                .contentShape(RoundedRectangle(cornerRadius: BKRadius.md))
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

/// The first screen's "continue where you left off": the last edited projects as cards in a row, newest first, and
/// "See all" for the full list. Every edit is saved by itself, so nothing has to be saved before leaving.
struct RecentProjectsStrip: View {
    let library: PhotoLibrary
    let projects: [EditProject]
    let onOpen: (EditProject) -> Void
    var onAll: (() -> Void)?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("Recent projects", "최근 프로젝트")).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                Spacer()
                if let onAll {
                    Button(tr("See all", "모두 보기"), action: onAll).font(.footnote).tint(.white.opacity(0.7))
                        .accessibilityIdentifier("recentProjectsAll")
                }
            }
            .padding(.horizontal, 16)
            if horizontalSizeClass == .regular {
                // a wide window: the projects as a grid, larger, none hidden past the edge
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], alignment: .leading, spacing: 14) {
                    cards(wide: true)
                }
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) { cards(wide: false) }
                        .padding(.horizontal, 16)
                }
            }
        }
        .frame(maxWidth: horizontalSizeClass == .regular ? 880 : 560)
        // the cards are 96 pt wide: at the largest text sizes their lines were cut to "0:…", "Edit…" (A5, 2026-11-28).
        // The rest of the start screen uses fixed sizes; this strip grows only as far as fits.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func cards(wide: Bool) -> some View {
        ForEach(projects) { project in
            Button { onOpen(project) } label: { RecentProjectCard(library: library, project: project, width: wide ? 150 : 96) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recentProject")
        }
    }
}

private struct RecentProjectCard: View {
    let library: PhotoLibrary
    let project: EditProject
    /// 96 on the phone; larger in the grid of a wide window.
    var width: CGFloat = 96
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.white.opacity(0.1)
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false) } }
                .overlay(alignment: .bottomTrailing) {
                    Text(formatDuration(project.keptDuration.seconds))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: BKRadius.xs)).padding(4)
                }
                .frame(width: width, height: width * 2 / 3)
                .clipShape(RoundedRectangle(cornerRadius: BKRadius.md))
                .contentShape(RoundedRectangle(cornerRadius: BKRadius.md))
            Text(RootView.cardName(of: project)).font(.caption2.weight(.medium)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.85)
                .accessibilityLabel(RootView.displayName(of: project))
            Text(project.modifiedAt, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: project.id) {
            if let id = project.clips.first?.assetIdentifier, let asset = library.asset(id: id) { image = await library.thumbnail(for: asset, side: width * 2) }
        }
    }
}
