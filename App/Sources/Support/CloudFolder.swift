import BOKKICore
import CryptoKit
import AVFoundation
import Foundation
import Photos
import UIKit

/// Uploads logs (and, only when asked, the videos of a project) to the "BOKKI Editor" folder in iCloud Drive, so they can be
/// pulled onto a Mac as exact originals (`tools/pull-icloud.sh`). Nothing is uploaded unless the person taps a button or agrees to the offer after a crash.
/// Layout: Logs/<device>-<time>/…   Videos/<project>-<time>/…   each folder with a manifest.json (name, bytes, SHA-256).
@MainActor @Observable
final class CloudFolder {
    enum State: Equatable {
        case idle
        case working(String)
        case done(String)
        case failed(String)
    }
    private(set) var state: State = .idle
    private(set) var isAvailable: Bool?

    nonisolated static let containerID = "iCloud.com.bokki.editor"

    var isWorking: Bool { if case .working = state { true } else { false } }

    /// The container's visible Documents folder, or nil when iCloud Drive is off / signed out.
    func documentsFolder() async -> URL? {
        let url = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: Self.containerID)?.appendingPathComponent("Documents", isDirectory: true) }.value
        isAvailable = url != nil
        if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    func refreshAvailability() async { _ = await documentsFolder() }

    // MARK: Logs

    func uploadLogs() async {
        guard !isWorking else { return }
        state = .working(tr("Preparing…", "준비하는 중…"))
        guard let root = await documentsFolder() else { state = .failed(Self.unavailableMessage); return }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let summary = AppLog.environmentSummary
        let folderName = "\(Self.machine)-\(Self.stamp())"
        let destination = root.appendingPathComponent("Logs/\(folderName)", isDirectory: true)
        let result: Result<Int, Error> = await Task.detached {
            do {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                var sources: [URL] = []
                let fm = FileManager.default
                // everything text-like that the app and its test tools leave in Documents (not the iCloud/Photos copies)
                for dir in [documents, documents.appendingPathComponent("Logs")] {
                    for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])) ?? [] {
                        if ["log", "txt", "json", "md"].contains(file.pathExtension.lowercased()) { sources.append(file) }
                    }
                }
                // the edit projects too (cuts, speeds, positions; no video), to look at a project that behaves wrongly
                var copied: [URL] = []
                let projects = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BOKKI/Projects")
                for file in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "json" {
                    // The shared Creator ID and its Photos references stay on the device.
                    guard let bytes = try? Data(contentsOf: file), let edit = try? EditProject.decode(bytes),
                          !edit.isCreatorProject else { continue }
                    var copy = destination.appendingPathComponent("project-" + file.lastPathComponent)
                    copy.deletePathExtension(); copy.appendPathExtension("json.txt")
                    try? fm.removeItem(at: copy)
                    if (try? fm.copyItem(at: file, to: copy)) != nil { copied.append(copy) }
                }
                try summary.write(to: destination.appendingPathComponent("device.txt"), atomically: true, encoding: .utf8)
                var entries: [Entry] = []
                for file in sources {
                    let target = destination.appendingPathComponent(file.lastPathComponent)
                    try? fm.removeItem(at: target)
                    try fm.copyItem(at: file, to: target)
                    entries.append(try Entry(file: target))
                }
                for file in copied { entries.append(try Entry(file: file)) }
                try Self.writeManifest(entries, summary: summary, to: destination)
                return .success(entries.count)
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let n): state = .done(tr("Uploaded \(n) log files to iCloud Drive › BOKKI Editor › Logs › \(folderName).", "로그 \(n)개를 iCloud Drive › BOKKI Editor › Logs › \(folderName)에 올렸습니다."))
        case .failure(let error): state = .failed(error.localizedDescription)
        }
        AppLog.shared.log("cloud: log upload \(state)")
    }

    // MARK: Videos

    /// The original files of every clip in the project (byte-exact, as Photos stores them) and its last exported video.
    func uploadVideos(of project: EditProject, library: PhotoLibrary) async {
        guard !isWorking else { return }
        state = .working(tr("Preparing…", "준비하는 중…"))
        guard let root = await documentsFolder() else { state = .failed(Self.unavailableMessage); return }
        let safeName = String(project.name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }.prefix(24))
        let folderName = "\(safeName)-\(Self.stamp())"
        let destination = root.appendingPathComponent("Videos/\(folderName)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            var wanted: [(label: String, id: String)] = project.clips.enumerated().map { ("source-\($0.offset + 1)", $0.element.assetIdentifier) }
            if let exported = project.lastExport { wanted.append(("export", exported.assetIdentifier)) }
            var entries: [Entry] = []
            for (index, item) in wanted.enumerated() {
                state = .working(tr("Uploading \(index + 1) of \(wanted.count)…", "\(index + 1)/\(wanted.count) 올리는 중…"))
                if let file = project.clips.first(where: { $0.assetIdentifier == item.id })?.editorFile {
                    let target = destination.appendingPathComponent("\(item.label)-\(file.lastPathComponent)")
                    try FileManager.default.copyItem(at: file, to: target)
                    entries.append(try await Task.detached { try Entry(file: target) }.value)
                    continue
                }
                guard let asset = library.asset(id: item.id) else { continue }
                let resources = PHAssetResource.assetResources(for: asset)
                guard let resource = resources.first(where: { $0.type == .fullSizeVideo }) ?? resources.first(where: { $0.type == .video }) else { continue }
                let name = "\(item.label)-\(resource.originalFilename)"
                let target = destination.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: target)
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = true
                try await PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: options)
                entries.append(try await Task.detached { try Entry(file: target) }.value)
            }
            guard !entries.isEmpty else { state = .failed(tr("No videos could be read from the library.", "앨범에서 읽을 수 있는 영상이 없습니다.")); return }
            try Self.writeManifest(entries, summary: AppLog.environmentSummary, to: destination)
            state = .done(tr("Uploaded \(entries.count) videos to iCloud Drive › BOKKI Editor › Videos › \(folderName). They may take a while to finish syncing.", "영상 \(entries.count)개를 iCloud Drive › BOKKI Editor › Videos › \(folderName)에 올렸습니다. 동기화가 끝나려면 시간이 걸릴 수 있습니다."))
        } catch {
            state = .failed(error.localizedDescription)
        }
        AppLog.shared.log("cloud: video upload \(state)")
    }

    /// The edit as a FINALiER project package (`.finalier`) in iCloud Drive › BOKKI Editor › Projects, with the videos it uses copied in,
    /// so FINALiER can open it. The cuts are exported as frames, and a deleted cut travels with them marked `is_deleted`
    /// so the sibling app can show the same film and still undo the delete (see `FinalierExport`).
    func exportFinalier(of project: EditProject, library: PhotoLibrary) async {
        guard !isWorking else { return }
        state = .working(tr("Preparing…", "준비하는 중…"))
        guard let root = await documentsFolder() else { state = .failed(Self.unavailableMessage); return }
        let parent = root.appendingPathComponent("Projects", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let builder = try FinalierExport.Builder(parent: parent, name: RootView.displayName(of: project))
            var failed = true
            defer { if failed { builder.cancel() } }
            // A deleted cut's video is copied too: the package keeps the cut so the delete can be undone, and a record
            // whose video is absent would be read as a broken clip rather than as a deleted one. In the usual case the
            // deleted cut is a piece of a video that is already being copied, so this adds no bytes.
            guard project.cuts.contains(where: { !$0.isDeleted }) else { state = .failed(tr("No kept cuts to export.", "남아 있는 컷이 없습니다.")); return }
            let used = FinalierExport.sourcesForPackage(project)
            var sources: [FinalierExport.Source] = []
            for (index, clip) in used.enumerated() {
                state = .working(tr("Copying video \(index + 1) of \(used.count)…", "영상 \(index + 1)/\(used.count) 복사하는 중…"))
                let target: URL, name: String
                if let key = clip.creatorPhotoID {
                    guard let photo = library.asset(id: key) else { throw PhotoError.notFound }
                    let still = try await library.creatorStill(photo, clipID: clip.id)
                    name = "photo.mov"
                    target = try builder.mediaURL(clipID: clip.id, fileName: name)
                    try FileManager.default.copyItem(at: still.url, to: target)
                } else if let file = clip.editorFile {
                    name = file.lastPathComponent
                    target = try builder.mediaURL(clipID: clip.id, fileName: name)
                    try FileManager.default.copyItem(at: file, to: target)
                } else {
                    guard let asset = library.asset(id: clip.assetIdentifier),
                          let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .fullSizeVideo })
                            ?? PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video }) else {
                        throw PhotoError.notFound
                    }
                    name = resource.originalFilename
                    target = try builder.mediaURL(clipID: clip.id, fileName: name)
                    let options = PHAssetResourceRequestOptions()
                    options.isNetworkAccessAllowed = true
                    try await PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: options)
                }
                let video = AVURLAsset(url: target)
                let fps = Double((try? await video.loadTracks(withMediaType: .video).first?.load(.nominalFrameRate)) ?? 0)
                let rate = FinalierExport.rational(fromFPS: fps)
                sources.append(.init(clipID: clip.id, fileName: name, fpsNumerator: rate.numerator, fpsDenominator: rate.denominator,
                                     frameCount: max(Int((clip.duration.seconds * Double(rate.numerator) / Double(rate.denominator)).rounded()), 1),
                                     width: clip.pixelWidth, height: clip.pixelHeight))
            }
            state = .working(tr("Writing the project…", "프로젝트를 쓰는 중…"))
            let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "0"
            let result = try builder.finish(project: project, sources: sources, appBuild: FinalierExport.appBuildPrefix + build)
            failed = false
            let notes = result.notes.isEmpty ? "" : " " + result.notes.joined(separator: " ")
            state = .done(tr("Saved \(result.packageURL.lastPathComponent) (\(result.clipCount) clips) to iCloud Drive › BOKKI Editor › Projects.", "\(result.packageURL.lastPathComponent) (클립 \(result.clipCount)개)을 iCloud Drive › BOKKI Editor › Projects에 저장했습니다.") + notes)
        } catch {
            state = .failed(error.localizedDescription)
        }
        AppLog.shared.log("cloud: finalier export \(state)")
    }

    func clearMessage() { if !isWorking { state = .idle } }

    // MARK: Helpers

    static var unavailableMessage: String {
        tr("iCloud Drive is not available. Sign in to iCloud and turn on iCloud Drive (and BOKKI Editor) in Settings.", "iCloud Drive를 사용할 수 없습니다. 설정에서 iCloud에 로그인하고 iCloud Drive(와 BOKKI Editor)를 켜 주세요.")
    }

    nonisolated static func stamp() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"; return f.string(from: Date())
    }

    nonisolated static var machine: String {
        var info = utsname(); uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }.replacingOccurrences(of: ",", with: "-")
    }

    struct Entry: Codable, Sendable {
        let name: String
        let bytes: Int64
        let sha256: String
        init(file: URL) throws {
            name = file.lastPathComponent
            bytes = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
            var hasher = SHA256()
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            sha256 = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    nonisolated static func writeManifest(_ entries: [Entry], summary: String, to folder: URL) throws {
        struct Manifest: Codable { let created: Date; let app: String; let files: [Entry] }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Manifest(created: Date(), app: summary, files: entries)).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
    }
}
