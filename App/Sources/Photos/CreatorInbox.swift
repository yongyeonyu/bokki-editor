import AVFoundation
import BOKKICore
import Foundation
import Observation
import Photos
import UniformTypeIdentifiers

extension UTType {
    static let bokkiCreator = UTType(importedAs: "com.bokki.creator.project", conformingTo: .json)
}

private enum CreatorFiles {
    static func root(_ url: URL) throws -> URL {
        let child = url.lastPathComponent == "BOKKI Creator" ? url : url.appendingPathComponent("BOKKI Creator", isDirectory: true)
        for folder in [url, child] {
            let flags = try folder.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey, .isSymbolicLinkKey])
            guard folder.isFileURL, flags.isDirectory == true, flags.isUbiquitousItem != true,
                  flags.isSymbolicLink != true else { throw CreatorProject.Problem.invalid }
        }
        return child
    }

    static func read(_ url: URL, expected: UUID? = nil) throws -> CreatorProject {
        guard url.isFileURL, url.pathExtension.lowercased() == "bokkicreator",
              let fileID = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
              expected == nil || expected == fileID else { throw CreatorProject.Problem.invalid }
        var error: NSError?
        var result: Result<CreatorProject, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            result = Result {
                let flags = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey])
                guard flags.isRegularFile == true, flags.isSymbolicLink != true, flags.isUbiquitousItem != true,
                      let size = flags.fileSize, size <= CreatorProject.byteLimit else { throw CreatorProject.Problem.invalid }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let bytes = try handle.read(upToCount: CreatorProject.byteLimit + 1) ?? Data()
                return try CreatorProject.read(bytes, expected: fileID)
            }
        }
        if let error { throw error }
        guard let result else { throw CreatorProject.Problem.invalid }
        return try result.get()
    }

    static func list(_ bookmark: Data, target: UUID?) throws -> ([CreatorProject], Int, Data?) {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let folder = try root(url)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        var docs: [CreatorProject] = [], invalid = 0
        for file in files where file.pathExtension.lowercased() == "bokkicreator" {
            try Task.checkCancellation()
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { invalid += 1; continue }
            if let target, id != target { continue }
            do { docs.append(try read(file, expected: id)) } catch { invalid += 1 }
        }
        let counts = Dictionary(grouping: docs, by: \.id)
        let safe = docs.filter { counts[$0.id]?.count == 1 }
        return (safe, invalid + docs.count - safe.count,
                stale ? try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) : nil)
    }
}

/// CAM is the only writer of the shared folder. The editor owns a separate cut list.
@MainActor @Observable final class CreatorInbox {
    private static let bookmarkKey = "creator.folder.v1"
    private static let photosKey = "creator.includePhotos"
    private var bookmark = UserDefaults.standard.data(forKey: bookmarkKey)
    var connected: Bool { bookmark != nil }
    private(set) var includePhotos = UserDefaults.standard.object(forKey: photosKey) as? Bool ?? true
    private(set) var busy = false
    private(set) var message: String?
    var requested: UUID?
    var wantsProjects = false
    var activeID: UUID?
    private var direct: CreatorProject?
    var hasDirectFile: Bool { direct != nil }
    private var linkedIDs = Set<UUID>()
    func canHandoff(_ id: UUID) -> Bool { connected && !busy && linkedIDs.contains(id) }
    private var revision = 0
    private(set) var pickerVersion = 0
    private(set) var needsPhotos = false
    private(set) var progress: String?
    @ObservationIgnored private var stopWork: (() -> Void)?

    private func supersede() {
        revision += 1
        stopWork?()
        stopWork = nil
        progress = nil
    }

    // A delayed Files callback must never replace a newer CAM handoff.
    func acceptsPicker(_ version: Int) -> Bool { pickerVersion == version }

    func cancelImport() {
        guard busy else { return }
        supersede()
        busy = false
        requested = nil
        message = tr("Stopped. Projects already saved are still available.",
                     "불러오기를 멈췄어요. 이미 저장된 프로젝트는 그대로 남아 있어요.")
    }

    func pickerFailed() {
        message = tr("Couldn’t open the selection. Choose a local CAM folder or project file again.",
                     "선택한 항목을 열 수 없어요. 기기 안의 CAM 폴더나 프로젝트 파일을 다시 선택하세요.")
    }

    private func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let ticket = revision
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try work()
        }
        stopWork = { task.cancel() }
        defer { if ticket == revision { stopWork = nil } }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }
    private var waitingForLink: UUID?

    // Opening the panel from Projects starts a new folder review. A previous
    // file or failed deep link must not redirect the folder's Refresh button.
    func beginFolderReview() {
        guard connected, !busy else { return }
        direct = nil
        waitingForLink = nil
        requested = nil
    }

    func disconnect() {
        supersede()
        pickerVersion += 1
        needsPhotos = false
        bookmark = nil
        linkedIDs.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        message = nil
        direct = nil
        waitingForLink = nil
        requested = nil
        busy = false
    }

    func setPhotos(_ value: Bool) {
        includePhotos = value
        UserDefaults.standard.set(value, forKey: Self.photosKey)
    }

    func connect(_ url: URL, store: ProjectStore, library: PhotoLibrary) async {
        supersede()
        let ticket = revision
        busy = true
        needsPhotos = false
        defer { if ticket == revision { busy = false; progress = nil } }
        do {
            let token = try await background {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                _ = try CreatorFiles.root(url)
                return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            guard ticket == revision, !Task.isCancelled else { return }
            bookmark = token
            linkedIDs.removeAll()
            UserDefaults.standard.set(token, forKey: Self.bookmarkKey)
            direct = nil
            requested = nil
            await refresh(store: store, library: library, manual: true)
        } catch {
            guard ticket == revision else { return }
            message = tr("Choose the local BOKKI Creator folder made by CAM.", "CAM이 만든 기기 내 BOKKI Creator 폴더를 선택해 주세요.")
        }
    }

    func receive(_ url: URL, store: ProjectStore, library: PhotoLibrary, present: Bool = true) async {
        pickerVersion += 1
        wantsProjects = present
        requested = nil
        direct = nil
        waitingForLink = CreatorProject.linkedID(url)
        supersede()
        let ticket = revision
        busy = true
        needsPhotos = false
        defer { if ticket == revision { busy = false; progress = nil } }
        if waitingForLink == nil {
            do {
                let doc = try await background {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try CreatorFiles.read(url)
                }
                guard ticket == revision else { return }
                direct = doc
            } catch {
                guard ticket == revision else { return }
                message = tr("This Creator file could not be opened.", "이 Creator 파일을 열 수 없어요. 기기에 저장한 프로젝트 파일을 확인하세요.")
                return
            }
        }
        await refresh(store: store, library: library, manual: true)
    }

    func refresh(store: ProjectStore, library: PhotoLibrary, manual: Bool = false) async {
        guard manual || (connected && !busy) else { return }
        guard !Task.isCancelled else { return }
        supersede()
        let ticket = revision
        busy = true
        needsPhotos = false
        defer { if ticket == revision { busy = false; progress = nil } }
        // A missing link can be retried manually, but never restricts a foreground scan.
        let target = manual ? waitingForLink : nil
        let single = manual ? direct : nil
        let photos = includePhotos
        do {
            var docs: [CreatorProject], skipped = 0
            if let single { docs = [single] }
            else if let bookmark {
                let fetched = try await background { try CreatorFiles.list(bookmark, target: target) }
                guard revision == ticket else { return }
                docs = fetched.0
                if let target { linkedIDs.remove(target) } else { linkedIDs.removeAll() }
                linkedIDs.formUnion(docs.map(\.id))
                skipped = fetched.1
                if let fresh = fetched.2 {
                    self.bookmark = fresh
                    UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
                }
            } else {
                message = tr("Connect the same local folder as CAM.", "CAM과 같은 기기 내 폴더를 연결해 주세요.")
                return
            }
            guard !docs.isEmpty else {
                message = skipped == 0 ? tr("No matching Creator project yet.", "아직 일치하는 Creator 프로젝트가 없어요.")
                    : tr("Check the project file and version.", "프로젝트 파일과 버전을 확인해 주세요.")
                return
            }
            library.refreshAuthorization()
            if !library.hasAccess && manual { await library.requestAccess() }
            guard revision == ticket else { return }
            guard library.hasAccess else {
                needsPhotos = true
                message = tr("Allow access to your shots in Photos and retry.", "사진 접근을 허용한 뒤 다시 불러오세요.")
                return
            }
            var added = 0, kept = 0, missing = 0, empty = 0
            var candidate: UUID?
            for (index, doc) in docs.enumerated() {
                guard !Task.isCancelled, revision == ticket else { return }
                progress = tr("Project \(index + 1) of \(docs.count)", "프로젝트 \(index + 1) / \(docs.count)")
                let existing = store.projects.first { $0.id == doc.id }
                if let existing, !existing.isCreatorProject { skipped += 1; continue }
                let explicit = manual && (single != nil || target == doc.id)
                if !explicit && store.creatorWasDeleted(doc.id) { continue }
                if single != nil || target == doc.id || (manual && docs.count == 1) { candidate = doc.id }
                // Even a visually unchanged timeline can have a redo stack after Undo.
                if let existing, doc.id == activeID || !existing.canRefreshCreator(from: doc, photos: photos)
                    || store.history(for: existing) != nil {
                    kept += 1
                    continue
                }
                guard !doc.selected(photos: photos).isEmpty else { empty += 1; continue }
                do {
                    let edit = try await background { try Self.resolve(doc, photos: photos) }
                    guard !Task.isCancelled, ticket == revision else { return }
                    // A user may start editing or delete the project while Photos resolves.
                    guard doc.id != activeID, store.projects.first(where: { $0.id == doc.id }) == existing,
                          existing.flatMap({ store.history(for: $0) }) == nil,
                          !store.creatorWasDeleted(doc.id) || explicit else { kept += 1; continue }
                    if store.saveCreator(edit, explicit: explicit) { added += 1 } else { skipped += 1 }
                } catch is CancellationError { return }
                catch CreatorProject.Problem.missing { missing += 1 }
                catch { skipped += 1 }
            }
            guard !Task.isCancelled, revision == ticket else { return }
            if manual {
                requested = candidate
                if missing + skipped + empty == 0 { waitingForLink = nil }
            }
            needsPhotos = missing > 0
            var lines = [tr("Updated \(added) · Kept \(kept)", "추가·갱신 \(added)개 · 유지 \(kept)개")]
            if missing > 0 {
                lines.append(tr("Missing shots in \(missing) projects. Check Photos access on this device, then refresh. Existing edits are safe.",
                                "\(missing)개 프로젝트의 원본을 찾지 못했어요. 이 기기의 사진 접근 범위를 확인한 후 다시 불러오세요. 기존 편집은 그대로예요."))
            }
            if skipped > 0 { lines.append(tr("Check \(skipped) project files.", "프로젝트 파일 \(skipped)개를 확인하세요.")) }
            if empty > 0 { lines.append(tr("No shots to add. Check Include photos.", "추가할 촬영본이 없어요. 사진 포함 설정을 확인하세요.")) }
            if manual || added + missing + skipped + empty > 0 { message = lines.joined(separator: "\n") }
        } catch {
            if ticket == revision && !Task.isCancelled { linkedIDs.removeAll(); message = tr("Reconnect the local BOKKI Creator folder.", "기기 내 BOKKI Creator 폴더를 다시 연결해 주세요.") }
        }
    }

    nonisolated private static func resolve(_ doc: CreatorProject, photos: Bool) throws -> EditProject {
        let items = doc.assets.filter { photos || $0.kind == .video }
        let kinds = Dictionary(uniqueKeysWithValues: items.map { ($0.localIdentifier, $0.kind) })
        var refs: [String: ClipRef] = [:]
        for start in stride(from: 0, to: items.count, by: 500) {
            try Task.checkCancellation()
            let keys = items[start..<min(start + 500, items.count)].map(\.localIdentifier)
            let fetch = PHAsset.fetchAssets(withLocalIdentifiers: keys, options: nil)
            for i in 0..<fetch.count {
                let asset = fetch.object(at: i)
                let photo = asset.mediaType == .image
                guard photo || asset.mediaType == .video else { continue }
                let id = asset.localIdentifier
                guard kinds[id] == (photo ? .photo : .video) else { continue }
                guard photo || (asset.duration.isFinite && asset.duration > 0 && asset.duration < 864_000) else { continue }
                let duration = CMTime(seconds: photo ? 3 : asset.duration, preferredTimescale: 600_000)
                refs[id] = ClipRef(assetIdentifier: (photo ? ClipRef.creatorPhotoPrefix : "") + id,
                    filename: photo ? tr("Photo", "사진") : tr("Video", "영상"), creationDate: asset.creationDate,
                    pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: RationalTime(duration))
            }
        }
        try Task.checkCancellation()
        return try doc.assemble(refs, photos: photos)
    }
}

extension PhotoLibrary {
    /// The cut list stores only a Photos reference. Generate the editor's
    /// three-second preview on demand, outside Projects and outside Photos.
    func creatorStill(_ asset: PHAsset, clipID: UUID) async throws -> AVURLAsset {
        guard asset.mediaType == .image else { throw PhotoError.notFound }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("creator-previews", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let date = asset.modificationDate?.timeIntervalSince1970.bitPattern ?? 0
        let url = cache.appendingPathComponent(clipID.uuidString + "-\(date).mov")
        if FileManager.default.fileExists(atPath: url.path) { return AVURLAsset(url: url) }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let request = PhotosRequest()
        let data: Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                let once = Once()
                let id = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { bytes, _, _, _ in
                    once.run { done.resume(returning: bytes) }
                }
                request.started(id)
            }
        } onCancel: { request.cancel() }
        try Task.checkCancellation()
        guard let data, let picture = StillMovie.image(from: data, maxSide: 1920) else { throw PhotoError.notFound }
        let scratch = cache.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try await BOKKICore.StillMovie.write(picture, seconds: 3, fps: 30, preserveAlpha: false, to: scratch)
        try Task.checkCancellation()
        if !FileManager.default.fileExists(atPath: url.path) { try FileManager.default.moveItem(at: scratch, to: url) }
        return AVURLAsset(url: url)
    }
}

#if DEBUG && targetEnvironment(simulator)
extension CreatorInbox {
    /// Only the named synthetic fixtures from make-framing-fixtures.sh and make-camera-photo.swift.
    func openSample(store: ProjectStore, library: PhotoLibrary) async {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // Export tests can push the three named inputs beyond the first page of the QA library.
        let result = PHAsset.fetchAssets(with: options)
        let times: [String: Double] = ["bk7-portrait.mov": 1, "cam-still.jpg": 3, "bk7-landscape.mov": 10]
        var found: [String: [String: Any]] = [:]
        for index in 0..<result.count {
            if found.count == times.count { break }
            let asset = result.object(at: index)
            guard let name = PHAssetResource.assetResources(for: asset).first?.originalFilename,
                  let time = times[name], found[name] == nil else { continue }
            found[name] = ["localIdentifier": asset.localIdentifier, "capturedAt": time, "duration": asset.duration,
                           "role": "primary", "kind": asset.mediaType == .image ? "photo" : "video"]
        }
        guard found.count == 3 else {
            wantsProjects = true
            message = "Missing synthetic Creator fixtures"
            return
        }
        let id = UUID()
        let testFolder = CommandLine.arguments.contains("-creator-folder")
        let sample: [String: Any] = ["version": 1, "id": id.uuidString, "name": testFolder ? "Bangkok folder" : "Bangkok", "updatedAt": 100, "assets": Array(found.values)]
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        let folder = parent.appendingPathComponent("BOKKI Creator", isDirectory: true)
        let url = folder.appendingPathComponent(id.uuidString + ".bokkicreator")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: parent) }
            try JSONSerialization.data(withJSONObject: sample).write(to: url)
            guard testFolder else {
                await receive(url, store: store, library: library)
                return
            }
            // No pre-existing folder may be replaced, even on a test simulator.
            guard !connected else { throw CreatorProject.Problem.invalid }
            await receive(URL(string: "bokkieditor://creator/" + UUID().uuidString)!, store: store, library: library, present: false)
            await connect(parent, store: store, library: library)
            defer { disconnect() }
            guard connected, !canHandoff(id) else { throw CreatorProject.Problem.invalid }
            await refresh(store: store, library: library)
            guard canHandoff(id), store.projects.contains(where: { $0.id == id }) else {
                throw CreatorProject.Problem.missing
            }
            await receive(URL(string: "bokkieditor://creator/" + id.uuidString)!, store: store, library: library, present: false)
            guard requested == id, canHandoff(id) else { throw CreatorProject.Problem.missing }
        } catch {
            message = "Creator fixture failed: \(error)"
            wantsProjects = true
            return
        }
        wantsProjects = true
    }
}
#endif
