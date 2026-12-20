import BOKKICore
import Foundation
import Photos

/// Opens a FINALiER `.finalier` project: its videos (kept inside the package) are added to the Photos library as new items,
/// and the timeline becomes a BOKKI edit with one cut per clip. Subtitle cues follow the project timeline. The package is never changed.
@MainActor
enum FinalierImporter {
    enum ImportError: LocalizedError {
        /// Videos the project only links to: the person picks the files (see `open(_:relinkFiles:…)`).
        case needsFiles([String])
        case notDownloaded
        case photos(String)
        var errorDescription: String? {
            switch self {
            case .needsFiles(let names):
                tr("These videos are linked from outside the project: \(names.joined(separator: ", ")). Pick the video files.",
                   "이 영상들은 프로젝트 밖에 연결되어 있습니다: \(names.joined(separator: ", ")). 영상 파일을 골라 주세요.")
            case .notDownloaded: tr("The project is still downloading from iCloud. Try again in a moment.", "프로젝트를 iCloud에서 아직 내려받는 중입니다. 잠시 후 다시 시도해 주세요.")
            case .photos(let reason): tr("Couldn't add the videos to your library: \(reason)", "영상을 앨범에 추가하지 못했습니다: \(reason)")
            }
        }
    }

    /// Imports the package at `url` (a folder chosen in Files) and returns the new project, already saved in `store`.
    static func open(_ url: URL, relinkFiles: [URL] = [], library: PhotoLibrary, store: ProjectStore, progress: @escaping (String) -> Void) async throws -> (project: EditProject, notes: [String]) {
        let scoped = url.startAccessingSecurityScopedResource()
        let pickedScopes = relinkFiles.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            for (file, started) in pickedScopes where started { file.stopAccessingSecurityScopedResource() }
        }
        progress(tr("Reading the project…", "프로젝트를 읽는 중…"))
        try await ensureDownloaded(url)
        var package = try FinalierImport.read(url)
        if !package.unavailable.isEmpty {
            let relinked = FinalierImport.relink(package, files: relinkFiles)
            if !relinked.stillMissing.isEmpty { throw ImportError.needsFiles(relinked.stillMissing) }
            package = relinked.package
        }

        if !library.hasAccess { await library.requestAccess() }
        guard library.hasAccess else {
            throw ImportError.photos(tr("Allow Photos access before importing the project.", "프로젝트를 열기 전에 사진 접근을 허용해 주세요."))
        }
        var refs: [UUID: ClipRef] = [:]
        let files = package.media.filter { $0.fileURL != nil }
        for (index, media) in files.enumerated() {
            progress(tr("Adding video \(index + 1) of \(files.count) to your library…", "영상 \(index + 1)/\(files.count)을 앨범에 추가하는 중…"))
            let id = try await addToLibrary(media.fileURL!, name: media.fileName)
            library.reload()
            guard let asset = library.asset(id: id) else { throw ImportError.photos(tr("the new video wasn't found", "추가한 영상을 찾지 못했습니다")) }
            refs[media.mediaID] = try await library.makeClip(for: asset).clip
        }
        let project = FinalierImport.project(from: package, refs: refs)
        guard store.save(project) else { throw ImportError.photos(tr("the project couldn't be saved", "프로젝트를 저장하지 못했습니다")) }
        AppLog.shared.log("finalier import: \(project.clips.count) videos, \(project.cuts.count) cuts from \(package.name)")
        var notes = package.notes.map { note -> String in
            // The deleted-cut note carries a count, so it cannot be a fixed pair
            // like the one below. Rendering it here also keeps the number in the
            // text true: it is the count of cuts that actually came back deleted.
            if note.contains("shown as deleted cuts") {
                let count = project.cuts.filter(\.isDeleted).count
                return tr(
                    "\(count) deleted \(count == 1 ? "clip is" : "clips are") shown as deleted cuts; restore one to bring it back.",
                    "삭제된 컷 \(count)개를 삭제 상태로 가져왔습니다. 되살리려면 하나를 복원하세요."
                )
            }
            return tr(note, note == "Analysis and settings are not imported." ? "분석 정보와 설정은 가져오지 않았습니다." : note)
        }
        let subtitleCount = project.subtitles?.count ?? 0
        if subtitleCount > 0 { notes.insert(tr("\(subtitleCount) subtitles imported.", "자막 \(subtitleCount)개를 가져왔습니다."), at: 0) }
        return (project, notes)
    }

    private static func addToLibrary(_ file: URL, name: String) async throws -> String {
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = name
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: file, options: options)
                box.id = request.placeholderForCreatedAsset?.localIdentifier
            }
        } catch { throw ImportError.photos(error.localizedDescription) }
        guard let id = box.id else { throw ImportError.photos("?") }
        return id
    }

    /// Files from iCloud Drive may be placeholders: ask for them and wait (up to two minutes) until every file is local.
    private static func ensureDownloaded(_ url: URL) async throws {
        let fm = FileManager.default
        func files() -> [URL] {
            guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey, .isRegularFileKey]) else { return [] }
            return enumerator.compactMap { $0 as? URL }
        }
        func pending() -> [URL] {
            files().filter { file in
                guard let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus else { return false }
                return status != .current
            }
        }
        var waiting = pending()
        guard !waiting.isEmpty else { return }
        for file in waiting { try? fm.startDownloadingUbiquitousItem(at: file) }
        for _ in 0..<120 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            waiting = pending()
            if waiting.isEmpty { return }
        }
        throw ImportError.notDownloaded
    }
}
