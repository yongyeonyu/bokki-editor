import BOKKICore
import Foundation

/// Edit data lives next to the app, one JSON file per project. The Photos originals are never touched.
@MainActor @Observable
final class ProjectStore {
    private(set) var projects: [EditProject] = []
    /// Projects deleted in this run: an editor that still has one open never writes it back.
    private var deleted: Set<UUID> = []
    let directory: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BOKKI/Projects", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        projects = files.filter { $0.pathExtension == "json" }
            .compactMap { try? EditProject.decode(Data(contentsOf: $0)) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    func url(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    @discardableResult
    func save(_ project: EditProject) -> Bool {
        guard !deleted.contains(project.id) else { return false }
        do {
            try project.jsonData().write(to: url(for: project.id), options: .atomic)
        } catch {
            return false
        }
        if let i = projects.firstIndex(where: { $0.id == project.id }) { projects[i] = project } else { projects.append(project) }
        projects.sort { $0.modifiedAt > $1.modifiedAt }
        return true
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
        projects.removeAll { $0.id == id }
        deleted.insert(id)
    }

    func projects(containingAsset id: String) -> [EditProject] {
        projects.filter { $0.clips.contains { $0.assetIdentifier == id } }
    }

    func isEdited(asset id: String) -> Bool { projects.contains { $0.clips.contains { $0.assetIdentifier == id } } }
}
