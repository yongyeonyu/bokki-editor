import BOKKICore
import Foundation
import Photos
import Observation
import UniformTypeIdentifiers

/// Opens a video picked in Files, whatever container it is in.
///
/// AVFoundation reads the file directly when it can. When it cannot (AVI, ASF/WMV, RealMedia, raw VC-1 …), the
/// bundled FFmpeg decode bridge reads it and the picture is re-encoded once into an H.264 MP4, which is then added
/// to the photo library like any other video — the editor only ever sees formats it can cut.
@MainActor
enum ExternalVideoImport {
    enum ImportError: LocalizedError {
        case unreadable(String)
        case unsupported(String)
        case photos(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): tr("Couldn't read \(name).", "\(name)을(를) 읽지 못했습니다.")
            case .unsupported(let reason): tr("This video can't be opened yet. \(reason)", "아직 열 수 없는 영상입니다. \(reason)")
            case .photos(let reason): tr("Couldn't add the video to your library: \(reason)", "영상을 앨범에 추가하지 못했습니다: \(reason)")
            }
        }
    }

    /// What the file turned out to be and how it was brought in, for the log and for the caller's message.
    struct Result {
        var asset: PHAsset
        var format: SourceFormat
        var route: FormatRoute
        var didNormalize: Bool
    }

    static func add(_ url: URL, library: PhotoLibrary, nativeOnly: Bool = false, progress: @escaping @MainActor (String) -> Void = { _ in }) async throws -> Result {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-import-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // Files can hand over a placeholder or a security-scoped URL that dies with the picker: take a copy first
        let local = work.appendingPathComponent(name)
        do {
            try await Task.detached(priority: .userInitiated) {
                let coordinator = NSFileCoordinator()
                var accessError: NSError?
                var copyError: Error?
                coordinator.coordinate(readingItemAt: url, options: [], error: &accessError) { file in
                    do {
                        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        guard info.isRegularFile == true, info.isSymbolicLink != true else {
                            throw CocoaError(.fileReadUnsupportedScheme)
                        }
                        try FileManager.default.copyItem(at: file, to: local)
                    } catch { copyError = error }
                }
                if let error = accessError ?? (copyError as NSError?) { throw error }
            }.value
        } catch { throw ImportError.unreadable(name) }
        try Task.checkCancellation()

        // 1. Can AVFoundation open it? Then nothing has to be converted.
        if let format = await FormatProbe.probe(local) {
            let route = FormatCatalog.route(format, nativeReadable: true)
            try Task.checkCancellation()
            progress(tr("Adding to your library…", "앨범에 추가하는 중…"))
            let asset = try await addToLibrary(local, name: name)
            library.reload()
            AppLog.shared.log("import: \(name) \(format.summary) → native")
            return Result(asset: asset, format: format, route: route, didNormalize: false)
        }

        // Incoming movies must not silently switch to a conversion that loses the original tags.
        if nativeOnly {
            throw ImportError.unsupported(tr("The file needs conversion. Open it in BOKKI Encoder first.",
                                             "변환이 필요한 파일이에요. BOKKI Encoder에서 먼저 열어 주세요."))
        }

        // 2. Only the bridge can read it.
        #if canImport(TaptionFFmpegDecodeBridge)
        guard let probe = FFmpegDecodeBridge.probeVideo(local) else {
            let why = FFmpegDecodeBridge.probeFailure(local)
            throw ImportError.unsupported(tr("the video inside \(name) uses a codec this build can't decode (\(why))",
                                             "\(name) 안의 영상 코덱은 이 빌드가 디코딩할 수 없습니다 (\(why))"))
        }
        let audio = FFmpegDecodeBridge.probeAudio(local)
        let format = SourceFormat(
            container: VideoContainer.forExtension(local.pathExtension),
            video: VideoCodec(bridgeName: probe.codecName),
            audio: audio.map { [AudioCodec(bridgeName: $0.codecName)] } ?? [],
            width: probe.width, height: probe.height,
            frameRate: probe.frameRate, duration: probe.duration, frameCount: probe.frameCount
        )
        switch FormatCatalog.route(format, nativeReadable: false) {
        case .unsupported(let reason):
            throw ImportError.unsupported(reason)
        case .native, .bridge:
            break
        }
        progress(tr("Converting \(format.container.displayName) · \(format.video.displayName)…", "\(format.container.displayName) · \(format.video.displayName) 변환 중…"))
        let normalized = work.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        // The conversion runs on its own thread and reports a percentage per frame batch; the relay folds those into
        // the same message on the main actor, so a long film shows how far along it is instead of one frozen line.
        let converting = tr("Converting \(format.container.displayName) · \(format.video.displayName)", "\(format.container.displayName) · \(format.video.displayName) 변환 중")
        let relay = ProgressRelay(progress)
        _ = try await VideoNormalizer.normalize(local, to: normalized) { fraction in
            relay.send(converting, percent: Int((fraction * 100).rounded()))
        }
        progress(tr("Adding to your library…", "앨범에 추가하는 중…"))
        let asset = try await addToLibrary(normalized, name: name)
        library.reload()
        AppLog.shared.log("import: \(name) \(format.summary) → normalized")
        return Result(asset: asset, format: format, route: .bridge, didNormalize: true)
        #else
        throw ImportError.unsupported(tr("This build has no decoder for that format.", "이 빌드에는 해당 형식의 디코더가 없습니다."))
        #endif
    }

    private static func addToLibrary(_ file: URL, name: String) async throws -> PHAsset {
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        // PhotoKit cannot roll back a submitted change. Check after any slow probe or conversion.
        try Task.checkCancellation()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = name
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: file, options: options)
                box.id = request.placeholderForCreatedAsset?.localIdentifier
            }
        } catch {
            throw ImportError.photos(error.localizedDescription)
        }
        guard let id = box.id else { throw ImportError.photos("?") }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = assets.firstObject else { throw ImportError.photos(tr("the new video wasn't found", "추가한 영상을 찾지 못했습니다")) }
        return asset
    }

    /// The content types the open panel offers: everything in the catalog, plus the generic video types.
    static var allowedContentTypes: [UTType] {
        var types: [UTType] = [.movie, .video, .audiovisualContent, .mpeg4Movie, .quickTimeMovie]
        for ext in FormatCatalog.openableExtensions {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }
}

/// Carries the conversion's percentage over to the main actor, dropping repeats so the label is not rewritten
/// for every frame batch.
private final class ProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var lastPercent = -1
    private let report: @MainActor (String) -> Void

    init(_ report: @escaping @MainActor (String) -> Void) { self.report = report }

    func send(_ text: String, percent: Int) {
        lock.lock()
        let changed = percent != lastPercent
        lastPercent = percent
        lock.unlock()
        guard changed else { return }
        let line = "\(text) \(percent)%"
        Task { @MainActor in report(line) }
    }
}


/// Retain access across a cold launch, project restoration and an open sheet.
/// The app writes nothing to Photos until the user accepts each file.
@MainActor @Observable final class IncomingMovies {
    final class Request: Identifiable {
        let id = UUID()
        let url: URL
        private let scoped: Bool
        init(_ url: URL) {
            self.url = url
            scoped = url.startAccessingSecurityScopedResource()
        }
        deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
    }

    private var pending: [Request] = []
    private var importing = false
    var first: Request? { importing ? nil : pending.first }

    // The queue outlives EditorView. Never offer the same file to a replacement
    // editor while PhotoKit is committing a copy for the previous editor.
    func begin(_ file: Request) -> Bool {
        guard first?.id == file.id else { return false }
        importing = true
        return true
    }

    func receive(_ url: URL) {
        guard url.isFileURL, url.host?.isEmpty != false, !url.hasDirectoryPath,
              ["mov", "mp4"].contains(url.pathExtension.lowercased()),
              !pending.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return }
        pending.append(Request(url))
    }

    func finish(_ file: Request) {
        guard pending.first?.id == file.id else { return }
        pending.removeFirst()
        importing = false
    }
}
