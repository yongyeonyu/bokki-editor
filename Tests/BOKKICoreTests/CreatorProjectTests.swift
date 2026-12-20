import AVFoundation
import XCTest
@testable import BOKKICore

final class CreatorProjectTests: XCTestCase {
    private let id = UUID()
    private func item(_ key: String, _ time: Double, video: Bool = false, role: String = "primary") -> [String: Any] {
        ["localIdentifier": key, "capturedAt": time, "kind": video ? "video" : "photo", "duration": 0, "role": role]
    }
    private func data(_ items: [[String: Any]], revision: Double = 100, version: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": version, "name": "방콕", "id": id.uuidString,
                                                      "updatedAt": revision, "assets": items])
    }
    private func build(_ doc: CreatorProject, photos: Bool = true, videoDuration: Double = 5) throws -> EditProject {
        let refs = doc.selected(photos: photos).map { item in
            let picture = item.kind == .photo
            let key = (picture ? ClipRef.creatorPhotoPrefix : "") + item.localIdentifier
            let length = CMTime(seconds: picture ? 3 : videoDuration, preferredTimescale: 600)
            return (item.localIdentifier, ClipRef(assetIdentifier: key, filename: "scene", creationDate: nil,
                      pixelWidth: 100, pixelHeight: 50, duration: RationalTime(length)))
        }
        return try doc.assemble(Dictionary(uniqueKeysWithValues: refs), photos: photos)
    }

    func testBangkokSortedAndGapPhotosStayWithinClosestShot() throws {
        let doc = try CreatorProject.read(data([item("v2", 20, video: true), item("inside", 12), item("after", 31),
            item("near2", 19), item("v1", 10, video: true), item("near1", 16), item("v1", 10, video: true)]))
        let edit = try build(doc)
        XCTAssertEqual(edit.name, "방콕")
        XCTAssertEqual(edit.cuts.compactMap { edit.clip($0.clipID)?.assetIdentifier }, ["v1", "v2"])
        XCTAssertEqual(edit.overlayList.compactMap { edit.clip($0.clipID)?.creatorPhotoID }, ["inside", "near1", "near2", "after"])
        XCTAssertEqual(edit.overlayList.map { $0.timelineStart.seconds }, [2, 4, 5, 9])
        XCTAssertTrue(edit.overlayList.allSatisfy { $0.duration.seconds == 1 })
        XCTAssertEqual(edit.timelineDuration.seconds, 10)
        let excluded = try build(doc, photos: false)
        XCTAssertEqual(excluded.clips.count, 2)
        XCTAssertTrue(excluded.overlayList.isEmpty)
    }

    func testPhotosOnlyShortClipsAndDenseBursts() throws {
        let pictures = [item("b", 2), item("a", 1)]
        let doc = try CreatorProject.read(data(pictures))
        let edit = try build(doc)
        XCTAssertEqual(edit.clips.compactMap(\.creatorPhotoID), ["a", "b"])
        XCTAssertTrue(edit.overlayList.isEmpty)
        XCTAssertThrowsError(try build(doc, photos: false))
        let short = try build(CreatorProject.read(data([item("video", 0, video: true), item("p", 4)])), videoDuration: 0.5)
        XCTAssertEqual(short.overlayList.first?.duration.seconds, 0.5)
        let burst = try build(CreatorProject.read(data(pictures + [item("video", 0, video: true)])), videoDuration: 0.5)
        XCTAssertEqual(burst.overlayList.map { $0.duration.seconds }, [0.25, 0.25])
        XCTAssertEqual(burst.overlayList.last?.timelineEnd.seconds, 0.5)
    }

    func testOnlyUnambiguousPairsCollapse() throws {
        let pair = [item("original", 10, role: "original"), item("done", 10, role: "processed")]
        let doc = try CreatorProject.read(data(pair))
        XCTAssertEqual(doc.selected(photos: true).map(\.localIdentifier), ["done"])
        XCTAssertEqual(doc.selected(photos: true, available: ["original"]).map(\.localIdentifier), ["original"])
        let ambiguous = try CreatorProject.read(data(pair + [item("more", 10, role: "processed")]))
        XCTAssertEqual(ambiguous.selected(photos: true).count, 3)
    }

    func testRevisionReopenAndUserEdits() throws {
        let items = [item("movie", 1, video: true), item("photo", 2)]
        let first = try CreatorProject.read(data(items))
        let later = try CreatorProject.read(data(items, revision: 100.5))
        var edit = try EditProject.decode(build(first).jsonData())
        XCTAssertTrue(edit.isCreatorProject)
        XCTAssertFalse(edit.canRefreshCreator(from: first, photos: true))
        XCTAssertTrue(edit.canRefreshCreator(from: later, photos: true))
        XCTAssertTrue(edit.canRefreshCreator(from: first, photos: false))
        edit.playhead = RationalTime(value: 1, timescale: 1)
        XCTAssertTrue(edit.canRefreshCreator(from: later, photos: true))
        edit.cuts[0].isDeleted = true
        XCTAssertFalse(edit.canRefreshCreator(from: later, photos: true))
        XCTAssertFalse(edit.canRefreshCreator(from: first, photos: false))
        XCTAssertFalse(try build(later).canRefreshCreator(from: first, photos: false))
    }

    func testUntrustedInputsAndMissingAssets() throws {
        let file = try data([item("movie", 1, video: true)])
        let doc = try CreatorProject.read(file, expected: id)
        XCTAssertThrowsError(try doc.assemble([:], photos: false))
        XCTAssertThrowsError(try CreatorProject.read(file, expected: UUID()))
        XCTAssertThrowsError(try CreatorProject.read(data([], version: 2)))
        XCTAssertThrowsError(try CreatorProject.read(data([item("a", 1), item("a", 2)])))
        XCTAssertThrowsError(try CreatorProject.read(data([item("file:///example", 1)])))
        XCTAssertThrowsError(try CreatorProject.read(data([item("bokki-sample:v1:1", 1)])))
        XCTAssertEqual(CreatorProject.linkedID(URL(string: "bokkieditor://creator/" + id.uuidString)!), id)
        XCTAssertThrowsError(try CreatorProject.read(data([item("invalid id", 1)])))
        XCTAssertNil(CreatorProject.linkedID(URL(string: "bokkieditor://creator/" + id.uuidString + "/")!))
        for link in ["bokkieditor://creator/bad", "https://creator/", "bokkieditor://creator/a/", "bokkieditor://user@creator/"] {
            XCTAssertNil(CreatorProject.linkedID(URL(string: link + id.uuidString)!))
        }
    }
}
