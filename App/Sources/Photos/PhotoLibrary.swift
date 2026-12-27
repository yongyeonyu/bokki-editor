import AVFoundation
import BOKKICore
import ImageIO
import Photos
import UIKit

enum PhotoError: LocalizedError {
    case unsupported(String)
    case notFound
    case saveFailed
    /// The original is only in iCloud and could not be downloaded (no connection, or iCloud refused).
    case inCloudOnly

    var errorDescription: String? {
        switch self {
        case .unsupported(let why): why
        case .notFound: tr("Couldn't find the video in your library. It may have been deleted, or access may be limited.", "앨범에서 영상을 찾을 수 없습니다. 삭제되었거나 접근 권한이 없을 수 있습니다.")
        case .saveFailed: tr("Couldn't save to your library.", "앨범에 저장하지 못했습니다.")
        case .inCloudOnly: tr("This video is stored in iCloud and couldn't be downloaded. Connect to the internet and try again.",
                              "이 영상은 iCloud에만 있어 내려받지 못했습니다. 인터넷에 연결한 뒤 다시 시도하세요.")
        }
    }
}

/// A Photos request that can be cancelled from a task's cancellation handler (which may run before the request starts).
final class PhotosRequest: @unchecked Sendable {
    private let manager: PHImageManager
    init(manager: PHImageManager = .default()) { self.manager = manager }
    private let lock = NSLock()
    private var id: PHImageRequestID?
    private var cancelled = false
    /// Remembers the request, or cancels it at once when the task was cancelled first.
    func started(_ requestID: PHImageRequestID) {
        lock.lock(); id = requestID; let cancel = cancelled; lock.unlock()
        if cancel { manager.cancelImageRequest(requestID) }
    }
    func cancel() {
        lock.lock(); cancelled = true; let requestID = id; lock.unlock()
        if let requestID { manager.cancelImageRequest(requestID) }
    }
}

/// Resumes a continuation at most once, even if the system calls a handler repeatedly.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func run(_ body: () -> Void) {
        lock.lock(); let first = !fired; fired = true; lock.unlock()
        if first { body() }
    }
}

@MainActor @Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @ObservationIgnored private var cachedAlbum: PHFetchResult<PHAsset>?
    private(set) var revision = 0
    @ObservationIgnored private var observing = false
    @ObservationIgnored private let imageManager = PHCachingImageManager()

    var hasAccess: Bool { status == .authorized || status == .limited }

    override init() {
        super.init()
        observeIfAllowed()
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in self.reload() }
    }

    func requestAccess() async {
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        observeIfAllowed()
        reload()
    }

    /// Returning from Settings must not require an app restart or an album query.
    func refreshAuthorization() {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current != status else { return }
        status = current
        observeIfAllowed()
        reload()
    }

    private func observeIfAllowed() {
        guard hasAccess, !observing else { return }
        PHPhotoLibrary.shared().register(self)
        observing = true
    }

    /// Authorization, imports and change notifications only invalidate the album.
    /// Opening a Creator project uses its explicit Photos IDs even after an album visit.
    func reload() {
        cachedAlbum = nil
        revision += 1
    }

    /// Only album views and explicit album navigation need the full list.
    var videos: PHFetchResult<PHAsset> {
        _ = revision  // Observe invalidation without publishing a change during view rendering.
        guard hasAccess else { return PHFetchResult<PHAsset>() }
        if let cachedAlbum { return cachedAlbum }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let album = PHAsset.fetchAssets(with: .video, options: options)
        cachedAlbum = album
        return album
    }

    func asset(id: String) -> PHAsset? {
        guard hasAccess, !id.hasPrefix("bokki-") else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// The size the video is shown at, with its rotation applied (Photos returns display-oriented thumbnails),
    /// so a portrait video shot sideways still reads as portrait. Nil when Photos gives no image.
    func displaySize(for asset: PHAsset) async -> CGSize? {
        await withCheckedContinuation { (c: CheckedContinuation<CGSize?, Never>) in
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            let once = Once()
            // aspect-fit into a square keeps the true proportions; only the size is used
            imageManager.requestImage(for: asset, targetSize: CGSize(width: 64, height: 64), contentMode: .aspectFit, options: options) { image, _ in
                once.run { c.resume(returning: image?.size) }
            }
        }
    }

    func thumbnail(for asset: PHAsset, side: CGFloat) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let request = PhotosRequest(manager: imageManager)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .highQualityFormat
                options.resizeMode = .fast
                options.isNetworkAccessAllowed = true
                let once = Once()
                request.started(imageManager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) { image, _ in
                    once.run { c.resume(returning: image) }
                })
            }
        } onCancel: { request.cancel() }
    }

    /// The video only if it already sits on this device as a plain file: nothing is downloaded, converted or copied.
    /// Used for the quick skim; slow-motion (composed) and iCloud-only videos answer nil and keep their still thumbnail.
    func localFileIfAvailable(for asset: PHAsset) async -> AVURLAsset? {
        guard !asset.mediaSubtypes.contains(.videoHighFrameRate) else { return nil }
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { (c: CheckedContinuation<AVURLAsset?, Never>) in
            let once = Once()
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { av, _, _ in
                once.run { c.resume(returning: av as? AVURLAsset) }
            }
        }
    }

    /// The video as a local file. The Photos library is read in place, nothing is copied; iCloud-only
    /// originals are downloaded first, reporting how far along (0…1) through `progress`. Cancelling the task cancels the
    /// download.
    func localVideo(for asset: PHAsset, progress: (@Sendable (Double) -> Void)? = nil) async throws -> AVURLAsset {
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        if let progress { options.progressHandler = { value, _, _, _ in progress(value) } }
        let request = PhotosRequest()
        let received: AVAsset = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<AVAsset, Error>) in
                let once = Once()
                request.started(PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { av, _, info in
                    once.run {
                        if let av { c.resume(returning: av) }
                        else if (info?[PHImageCancelledKey] as? Bool) == true { c.resume(throwing: CancellationError()) }
                        else if (info?[PHImageResultIsInCloudKey] as? Bool) == true { c.resume(throwing: PhotoError.inCloudOnly) }
                        else if let error = info?[PHImageErrorKey] as? Error {
                            c.resume(throwing: (error as NSError).domain == NSURLErrorDomain ? PhotoError.inCloudOnly : error)
                        }
                        else { c.resume(throwing: PhotoError.unsupported(tr("This video couldn't be loaded.", "이 영상을 불러오지 못했습니다."))) }
                    }
                })
            }
        } onCancel: { request.cancel() }
        if let file = received as? AVURLAsset { return file }
        // Slow-motion (and other composed) videos: Photos hands over a composition. It is written out once as an ordinary
        // movie (lossless where possible) and edited from there.
        return try await flattened(received, of: asset)
    }

    /// Where flattened copies live: the system may delete them when space is short; they are made again on demand.
    private static var flattenedFolder: URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("flattened", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // A Photos edit may be requested by several clips, including from different library instances.
    private static var flattening: [URL: Task<URL, Error>] = [:]

    private func flattened(_ composed: AVAsset, of asset: PHAsset) async throws -> AVURLAsset {
        let safe = asset.localIdentifier.replacingOccurrences(of: "/", with: "_")
        let stamp = Int(asset.modificationDate?.timeIntervalSince1970 ?? 0)
        let url = Self.flattenedFolder.appendingPathComponent("\(safe)-\(stamp).mov")
        try Task.checkCancellation()
        if let pending = Self.flattening[url] {
            let cached = try await pending.value
            try Task.checkCancellation()
            return AVURLAsset(url: cached)
        }
        let task = Task<URL, Error> {
            let files = FileManager.default
            if files.fileExists(atPath: url.path), (try? await AVURLAsset(url: url).load(.isPlayable)) == true {
                return url
            }
            let temporary = url.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).mov")
            defer { try? files.removeItem(at: temporary) }
            _ = try await Flattener.flatten(composed, to: temporary)
            guard try await AVURLAsset(url: temporary).load(.isPlayable) else { throw PhotoError.notFound }
            if files.fileExists(atPath: url.path) {
                _ = try files.replaceItemAt(url, withItemAt: temporary)
            } else {
                try files.moveItem(at: temporary, to: url)
            }
            return url
        }
        Self.flattening[url] = task
        defer { Self.flattening[url] = nil }
        let cached = try await task.value
        try Task.checkCancellation()
        return AVURLAsset(url: cached)
    }

    func makeClip(for asset: PHAsset, progress: (@Sendable (Double) -> Void)? = nil) async throws -> (clip: ClipRef, video: AVURLAsset) {
        let video = try await localVideo(for: asset, progress: progress)
        guard let track = try await video.loadTracks(withMediaType: .video).first else {
            throw PhotoError.unsupported(tr("There is no video track.", "영상 트랙이 없습니다."))
        }
        let end = try await track.load(.timeRange).end
        let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? tr("Video", "영상")
        let clip = ClipRef(assetIdentifier: asset.localIdentifier, filename: name, creationDate: asset.creationDate,
                           pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: RationalTime(end))
        return (clip, video)
    }

    /// Adds the file as a NEW item (never touches the original). It is dated now, so it appears at the top of the
    /// library like a fresh recording (an original's old date would sort it back in time, out of sight); the location
    /// is the original's.
    func saveVideo(at url: URL, like original: PHAsset?) async throws -> String {
        let box = IDBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .video, fileURL: url, options: options)
            request.creationDate = Date()
            request.location = original?.location
            box.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw PhotoError.saveFailed }
        return id
    }

    /// A copy of a saved video as a plain file in a temporary folder, for the share sheet (the Photos library only hands
    /// out its videos through PhotoKit). The caller deletes the returned file's folder when the sheet closes.
    func shareableCopy(of assetID: String) async throws -> URL {
        guard let asset = asset(id: assetID) else { throw PhotoError.notFound }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizeVideo }) ?? resources.first(where: { $0.type == .video }) else {
            throw PhotoError.notFound
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: options)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return target
    }

    /// Adds a still image as a NEW photo, keeping the video's date and location.
    func savePhoto(_ image: UIImage, like original: PHAsset?) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let data = image.heicData() ?? image.jpegData(compressionQuality: 0.95) {
                request.addResource(with: .photo, data: data, options: nil)
            }
            request.creationDate = Date()
            request.location = original?.location
        }
    }

    final class IDBox: @unchecked Sendable { var id: String? }
}

private extension UIImage {
    func heicData() -> Data? {
        guard let cg = cgImage else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
