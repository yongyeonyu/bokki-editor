import Foundation
import BOKKICore

// These types deliberately have no connection to PhotoKit or the device.
protocol PHPhotoLibraryChangeObserver {}
struct PHChange {}
struct PHCachingImageManager {}
struct PHPhotoLibrary {
    enum Status { case denied, limited, authorized }
    enum Level { case readWrite }
    static var permission = Status.denied
    static func authorizationStatus(for: Level) -> Status { permission }
    static func requestAuthorization(for: Level) async -> Status { permission }
    static func shared() -> Self { Self() }
    func register(_: PHPhotoLibraryChangeObserver) {}
}
final class PHFetchOptions { var sortDescriptors: [NSSortDescriptor]? }
struct PHFetchResult<Item> {
    var items: [Item] = []
    var count: Int { items.count }
    var firstObject: Item? { items.first }
    func object(at index: Int) -> Item { items[index] }
}
struct PHAsset {
    enum Kind { case image, video }
    let localIdentifier: String
    var mediaType: Kind { localIdentifier == "photo" ? .image : .video }
    let pixelWidth = 320, pixelHeight = 180
    var duration: Double { localIdentifier == "second" ? 4 : 3 }
    let creationDate: Date? = nil
    static var albumReads = 0
    static var batches: [[String]] = []
    static func fetchAssets(with kind: Kind, options: PHFetchOptions) -> PHFetchResult<Self> {
        precondition(kind == .video && options.sortDescriptors?.first?.ascending == false)
        albumReads += 1
        return PHFetchResult(items: [Self(localIdentifier: "album-only")])
    }
    static func fetchAssets(withLocalIdentifiers ids: [String], options: PHFetchOptions?) -> PHFetchResult<Self> {
        batches.append(ids)
        return PHFetchResult(items: ids.filter { $0 != "missing" }.map(Self.init(localIdentifier:)))
    }
}

@main struct ScopeCheck {
    static func project(_ ids: [String]) throws -> CreatorProject {
        let shots: [[String: Any]] = ids.enumerated().map { i, id in
            ["localIdentifier": id, "kind": id == "photo" ? "photo" : "video",
             "role": "primary", "capturedAt": i, "duration": 3]
        }
        return try CreatorProject.read(JSONSerialization.data(withJSONObject:
            ["version": 1, "name": "Synthetic", "id": UUID().uuidString, "updatedAt": 1, "assets": shots]))
    }

    @MainActor static func main() async throws {
        let library = PhotoLibrary()
        precondition(library.videos.count == 0 && library.asset(id: "denied") == nil)
        PHPhotoLibrary.permission = .limited
        await library.requestAccess()
        let ids = (0..<501).map { "v-\($0)" }
        let manifest = try project(ids + ["photo"])
        let videoOnly = try CreatorLookup.resolve(manifest, photos: false)
        precondition(videoOnly.cuts.count == 501 && PHAsset.batches == [Array(ids.prefix(500)), [ids[500]]])
        PHAsset.batches = []
        PHPhotoLibrary.permission = .authorized
        let authorized = PhotoLibrary()
        let edit = try CreatorLookup.resolve(project(["first", "photo"]), photos: true)
        precondition(edit.overlayList.count == 1 && PHAsset.batches == [["first", "photo"]])
        do {
            _ = try CreatorLookup.resolve(project(["missing"]), photos: true)
            preconditionFailure("Missing ID must not be replaced by an album item")
        } catch CreatorProject.Problem.missing {}
        precondition(PHAsset.batches.last == ["missing"] && PHAsset.albumReads == 0)
        print("Creator: no album reads at launch, permission grant, 500+1 IDs, overlay or missing asset")
        precondition(authorized.videos.count == 1 && authorized.videos.count == 1 && PHAsset.albumReads == 1)
        let revision = authorized.revision
        authorized.photoLibraryDidChange(PHChange())
        for _ in 0..<100 where authorized.revision == revision { await Task.yield() }
        precondition(authorized.revision > revision && PHAsset.albumReads == 1)
        _ = try CreatorLookup.resolve(project(["later"]), photos: false)
        precondition(authorized.asset(id: "later") != nil && PHAsset.albumReads == 1)
        precondition(authorized.videos.count == 1 && PHAsset.albumReads == 2)
        PHPhotoLibrary.permission = .denied
        await authorized.requestAccess()
        precondition(authorized.videos.count == 0 && PHAsset.albumReads == 2)
        print("Album: one read per visit after invalidation, zero extra reads after changes, Creator reopen or denial")
    }
}
