import BOKKICore
import Foundation
import Photos

/// Six short sample videos of a day at the sea (and one picture of the living room the movie ends up in), shipped
/// in the app so someone without videos of their own — or App Review — can try the editor straight away.
///
/// The editor only ever works on Photos videos (a project points at `PHAsset`s), so the samples are put into the
/// library once, in an album of their own, and reused after that. Nothing is added unless the person asks for it.
@MainActor
enum SampleVideos {
    static let albumTitle = "BOKKI Samples"
    private static let idsKey = "sampleVideoAssetIDs"

    /// The sample videos in the order they play.
    static var files: [URL] {
        (1...6).compactMap { Bundle.main.url(forResource: "sample-\($0)", withExtension: "mp4") }
    }

    static var picture: URL? { Bundle.main.url(forResource: "sample-room", withExtension: "jpg") }

    /// The samples as Photos videos, in play order: the ones added before when they are all still there, otherwise
    /// added now (with the picture) to the "BOKKI Samples" album.
    static func assets(library: PhotoLibrary) async throws -> [PHAsset] {
        if let ids = UserDefaults.standard.stringArray(forKey: idsKey), ids.count == files.count {
            let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var byID: [String: PHAsset] = [:]
            found.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
            let ordered = ids.compactMap { byID[$0] }
            if ordered.count == ids.count { return ordered }
        }

        final class Box: @unchecked Sendable { var ids: [String] = [] }
        let box = Box()
        let videos = files, picture = picture
        guard videos.count == 6 else { throw ExternalVideoImport.ImportError.photos(tr("the samples are missing from the app", "앱에 샘플이 없습니다")) }
        let album = existingAlbum()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                var placeholders: [PHObjectPlaceholder] = []
                for url in videos {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = url.lastPathComponent
                    options.shouldMoveFile = false
                    request.addResource(with: .video, fileURL: url, options: options)
                    if let placeholder = request.placeholderForCreatedAsset {
                        placeholders.append(placeholder)
                        box.ids.append(placeholder.localIdentifier)
                    }
                }
                if let picture {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: picture, options: nil)
                    if let placeholder = request.placeholderForCreatedAsset { placeholders.append(placeholder) }
                }
                let change = album.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                    ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumTitle)
                change.addAssets(placeholders as NSArray)
            }
        } catch {
            throw ExternalVideoImport.ImportError.photos(error.localizedDescription)
        }
        UserDefaults.standard.set(box.ids, forKey: idsKey)
        library.reload()
        let found = PHAsset.fetchAssets(withLocalIdentifiers: box.ids, options: nil)
        var byID: [String: PHAsset] = [:]
        found.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        let ordered = box.ids.compactMap { byID[$0] }
        guard ordered.count == videos.count else {
            throw ExternalVideoImport.ImportError.photos(tr("the samples weren't found after adding them", "추가한 샘플을 찾지 못했습니다"))
        }
        return ordered
    }

    private static func existingAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumTitle)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }
}
