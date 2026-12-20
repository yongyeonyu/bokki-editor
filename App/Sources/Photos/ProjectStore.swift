import BOKKICore
import Foundation

/// Edit data lives next to the app, one JSON file per project. The Photos originals are never touched.
@MainActor @Observable
final class ProjectStore {
    private(set) var projects: [EditProject] = []
    /// Projects deleted in this run: an editor that still has one open never writes it back.
    private var deleted: Set<UUID> = []
    let directory: URL
    let creator = CreatorInbox()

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

    private func historyURL(_ id: UUID) -> URL { url(for: id).deletingPathExtension().appendingPathExtension("undo") }

    func history(for project: EditProject) -> (undo: [EditProject], redo: [EditProject])? {
        guard !deleted.contains(project.id),
              let data = try? Data(contentsOf: historyURL(project.id), options: .mappedIfSafe),
              let saved = try? Data(contentsOf: url(for: project.id)) else { return nil }
        return CutHistory.restore(data, for: project, savedData: saved)
    }

    @discardableResult
    func save(_ project: EditProject, undo: [EditProject] = [], redo: [EditProject] = []) -> Bool {
        guard !deleted.contains(project.id) else { return false }
        let saved: Data
        do {
            saved = try project.jsonData()
            try saved.write(to: url(for: project.id), options: .atomic)
        } catch {
            return false
        }
        // History is optional. A storage error here must never prevent the project itself from being saved.
        let history = historyURL(project.id)
        if let data = try? CutHistory.encode(for: project, savedData: saved, undo: undo, redo: redo) {
            do { try data.write(to: history, options: .atomic) }
            catch { try? FileManager.default.removeItem(at: history) }
        } else {
            try? FileManager.default.removeItem(at: history)
        }
        if let i = projects.firstIndex(where: { $0.id == project.id }) { projects[i] = project } else { projects.append(project) }
        projects.sort { $0.modifiedAt > $1.modifiedAt }
        return true
    }

    func creatorWasDeleted(_ id: UUID) -> Bool {
        UserDefaults.standard.bool(forKey: "creator.removed." + id.uuidString)
    }

    func saveCreator(_ project: EditProject, explicit: Bool) -> Bool {
        guard project.isCreatorProject else { return false }
        if !explicit && creatorWasDeleted(project.id) { return false }
        // Never replace an unreadable local project merely because it was absent from the list.
        if !projects.contains(where: { $0.id == project.id }) && FileManager.default.fileExists(atPath: url(for: project.id).path) { return false }
        let removed = deleted.remove(project.id)
        guard save(project) else {
            if let removed { deleted.insert(removed) }
            return false
        }
        UserDefaults.standard.removeObject(forKey: "creator.removed." + project.id.uuidString)
        return true
    }

    func delete(_ id: UUID) {
        if projects.contains(where: { $0.id == id && $0.isCreatorProject }) {
            UserDefaults.standard.set(true, forKey: "creator.removed." + id.uuidString)
        }
        try? FileManager.default.removeItem(at: url(for: id))
        try? FileManager.default.removeItem(at: historyURL(id))
        projects.removeAll { $0.id == id }
        deleted.insert(id)
    }

    func projects(containingAsset id: String) -> [EditProject] {
        projects.filter { $0.clips.contains { $0.assetIdentifier == id } }
    }

    func isEdited(asset id: String) -> Bool { projects.contains { $0.clips.contains { $0.assetIdentifier == id } } }
}
