import BOKKICore
import Foundation
import Photos

/// Six short sample videos of a day at the sea, shipped in the app so someone without videos of their own — or App
/// Review — can try the editor straight away.
///
/// The editor only ever works on Photos videos (a project points at `PHAsset`s), so the samples are put into the
/// library once and reused after that; a sample deleted from Photos is put back on its own, never the whole set
/// again. With full access they go into an album of their own; with limited access (no albums to see or make) they
/// are only added, and Photos puts them in the app's selection. Nothing is added unless the person asks for it.
@MainActor
enum SampleVideos {
    static let albumTitle = "BOKKI Samples"
    private static let idsKey = "sampleVideoAssetIDs"

    /// The sample videos in the order they play.
    static var files: [URL] {
        (1...6).compactMap { Bundle.main.url(forResource: "sample-\($0)", withExtension: "mp4") }
    }

    /// The samples as Photos videos, in play order. Samples added before and still there are reused; the missing
    /// ones are added now.
    static func assets(library: PhotoLibrary) async throws -> [PHAsset] {
        let videos = files
        guard videos.count == 6 else { throw ExternalVideoImport.ImportError.photos(tr("the samples are missing from the app", "앱에 샘플이 없습니다")) }

        // one stored id per sample (an empty string for none yet); older or broken lists start over
        var ids = UserDefaults.standard.stringArray(forKey: idsKey) ?? []
        if ids.count != videos.count { ids = Array(repeating: "", count: videos.count) }
        let present = assetsByID(ids.filter { !$0.isEmpty })
        let missing = videos.indices.filter { present[ids[$0]] == nil }

        if !missing.isEmpty {
            let fullAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
            let album = fullAccess ? existingAlbum() : nil
            final class Box: @unchecked Sendable { var ids: [Int: String] = [:] }
            let box = Box()
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    var placeholders: [PHObjectPlaceholder] = []
                    for index in missing {
                        let url = videos[index]
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.originalFilename = url.lastPathComponent
                        options.shouldMoveFile = false
                        request.addResource(with: .video, fileURL: url, options: options)
                        if let placeholder = request.placeholderForCreatedAsset {
                            placeholders.append(placeholder)
                            box.ids[index] = placeholder.localIdentifier
                        }
                    }
                    guard fullAccess else { return }
                    let change = album.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                        ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumTitle)
                    change.addAssets(placeholders as NSArray)
                }
            } catch {
                throw ExternalVideoImport.ImportError.photos(error.localizedDescription)
            }
            for (index, id) in box.ids { ids[index] = id }
            UserDefaults.standard.set(ids, forKey: idsKey)
            library.reload()
        }

        let found = assetsByID(ids)
        let ordered = ids.compactMap { found[$0] }
        guard ordered.count == videos.count else {
            throw ExternalVideoImport.ImportError.photos(tr("the samples weren't found after adding them", "추가한 샘플을 찾지 못했습니다"))
        }
        return ordered
    }

    /// The assets still in the library for these local identifiers.
    private static func assetsByID(_ ids: [String]) -> [String: PHAsset] {
        guard !ids.isEmpty else { return [:] }
        var byID: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        return byID
    }

    private static func existingAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumTitle)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }
}
