import BOKKICore
import SwiftUI

struct ProjectsTab: View {
    let library: PhotoLibrary
    let store: ProjectStore
    let onOpen: (EditProject) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if store.projects.isEmpty {
                    ContentUnavailableView("편집한 프로젝트가 없습니다", systemImage: "scissors",
                                           description: Text("앨범에서 영상을 골라 편집을 시작하면 여기에 저장돼요. 원본은 앨범에 그대로 남습니다."))
                } else {
                    List {
                        ForEach(store.projects) { project in
                            Button { onOpen(project) } label: { ProjectRow(library: library, project: project) }
                                .tint(.primary)
                        }
                        .onDelete { offsets in offsets.map { store.projects[$0].id }.forEach(store.delete) }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("프로젝트")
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
                Text(project.name).fontWeight(.medium).lineLimit(1)
                let deleted = project.cuts.filter(\.isDeleted).count
                Text("영상 \(project.clips.count)개 · 컷 \(project.cuts.count)개" + (deleted > 0 ? " (삭제 \(deleted))" : "") + " · \(formatDuration(project.keptDuration.seconds))")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(project.modifiedAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.tertiary)
                    if project.lastExport != nil {
                        Label("내보냄", systemImage: "checkmark.seal").font(.caption2).foregroundStyle(.green)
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
