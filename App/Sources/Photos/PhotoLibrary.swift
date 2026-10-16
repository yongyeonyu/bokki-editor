import AVFoundation
import BOKKICore
import ImageIO
import Photos
import UIKit

enum PhotoError: LocalizedError {
    case unsupported(String)
    case notFound
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .unsupported(let why): why
        case .notFound: tr("Couldn't find the video in your library. It may have been deleted, or access may be limited.", "앨범에서 영상을 찾을 수 없습니다. 삭제되었거나 접근 권한이 없을 수 있습니다.")
        case .saveFailed: tr("Couldn't save to your library.", "앨범에 저장하지 못했습니다.")
        }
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
    private(set) var videos = PHFetchResult<PHAsset>()
    private(set) var revision = 0
    @ObservationIgnored private let imageManager = PHCachingImageManager()

    var hasAccess: Bool { status == .authorized || status == .limited }

    override init() {
        super.init()
        if hasAccess { reload() }
        PHPhotoLibrary.shared().register(self)
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in self.reload() }
    }

    func requestAccess() async {
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if hasAccess { reload() }
    }

    func reload() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        videos = PHAsset.fetchAssets(with: .video, options: options)
        revision += 1
    }

    func asset(id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func thumbnail(for asset: PHAsset, side: CGFloat) async -> UIImage? {
        await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            let once = Once()
            imageManager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) { image, _ in
                once.run { c.resume(returning: image) }
            }
        }
    }

    /// The video as a local file. The Photos library is read in place, nothing is copied; iCloud-only
    /// originals are downloaded first.
    func localVideo(for asset: PHAsset) async throws -> AVURLAsset {
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<AVURLAsset, Error>) in
            let once = Once()
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { av, _, info in
                once.run {
                    if let url = av as? AVURLAsset {
                        c.resume(returning: url)
                    } else if let error = info?[PHImageErrorKey] as? Error {
                        c.resume(throwing: error)
                    } else {
                        c.resume(throwing: PhotoError.unsupported(tr("Composed videos such as slow-motion aren't supported yet.", "슬로모션처럼 합성된 영상은 아직 지원하지 않습니다.")))
                    }
                }
            }
        }
    }

    func makeClip(for asset: PHAsset) async throws -> (clip: ClipRef, video: AVURLAsset) {
        let video = try await localVideo(for: asset)
        guard let track = try await video.loadTracks(withMediaType: .video).first else {
            throw PhotoError.unsupported(tr("There is no video track.", "영상 트랙이 없습니다."))
        }
        let end = try await track.load(.timeRange).end
        let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? tr("Video", "영상")
        let clip = ClipRef(assetIdentifier: asset.localIdentifier, filename: name, creationDate: asset.creationDate,
                           pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: RationalTime(end))
        return (clip, video)
    }

    /// Adds the file as a NEW item (never touches the original), keeping the original's date and location.
    func saveVideo(at url: URL, like original: PHAsset?) async throws -> String {
        let box = IDBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .video, fileURL: url, options: options)
            request.creationDate = original?.creationDate
            request.location = original?.location
            box.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw PhotoError.saveFailed }
        return id
    }

    /// Adds a still image as a NEW photo, keeping the video's date and location.
    func savePhoto(_ image: UIImage, like original: PHAsset?) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let data = image.heicData() ?? image.jpegData(compressionQuality: 0.95) {
                request.addResource(with: .photo, data: data, options: nil)
            }
            request.creationDate = original?.creationDate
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
