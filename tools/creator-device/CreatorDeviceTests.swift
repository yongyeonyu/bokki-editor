import BOKKICore
import CoreMedia
import XCTest

/// Runs in the disposable test host. The project directory, defaults and mock
/// Photos IDs are all independent of the installed Editor and real library.
final class CreatorDeviceTests: XCTestCase {
    func testRestoreOneFrameKeepsHiddenScenesOutOfPreview() throws {
        var edit = EditProject(name: "Synthetic")
        for i in 0..<4 {
            edit.addClip(ClipRef(assetIdentifier: "test-\(i)", filename: "synthetic.mov",
                                 creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                                 duration: RationalTime(value: 90, timescale: 30)))
        }
        edit.cuts[1].isDeleted = true
        edit.cuts[2].isDeleted = true
        let target = edit.cuts[2]
        let selection = CMTimeRange(start: CMTime(value: 15, timescale: 30),
                                    duration: CMTime(value: 1, timescale: 30))
        let before = edit.restorationPreview(target, selection: selection, restored: false)
        let after = edit.restorationPreview(target, selection: selection, restored: true)
        XCTAssertEqual(before.map { $0.clipID }, [edit.cuts[0].clipID, edit.cuts[3].clipID])
        XCTAssertEqual(after.map { $0.range.duration.seconds }, [1, 1.0/30, 1])
        XCTAssertTrue(edit.cuts[2].isDeleted)
        try edit.restoreScene(target.id, in: selection)
        XCTAssertEqual(edit.cuts.filter { !$0.isDeleted }.count, 3)
        XCTAssertThrowsError(try edit.restoreScene(target.id, in: selection))
    }

    @MainActor func testScopedImportAndManualEditsSurviveRefresh() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = temp.appendingPathComponent("BOKKI Creator", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = ProjectStore(directory: temp.appendingPathComponent("Local"))
        let inbox = store.creator
        XCTAssertFalse(inbox.connected)
        defer { inbox.disconnect() }
        let id = UUID()
        let url = folder.appendingPathComponent(id.uuidString + ".bokkicreator")
        let link = try XCTUnwrap(URL(string: "bokkieditor://creator/" + id.uuidString))
        func write(_ revision: Int, missing: Bool = false) throws {
            let items: [[String: Any]] = [
                ["localIdentifier": missing ? "missing" : "second", "kind": "video", "capturedAt": 12, "duration": 4, "role": "primary"],
                ["localIdentifier": "photo", "kind": "photo", "capturedAt": 3, "duration": 0, "role": "primary"],
                ["localIdentifier": "first", "kind": "video", "capturedAt": 1, "duration": 3, "role": "primary"]
            ]
            try JSONSerialization.data(withJSONObject: ["version": 1, "id": id.uuidString, "name": "Synthetic", "updatedAt": revision, "assets": items]).write(to: url, options: .atomic)
        }
        try write(1)
        PHAsset.batches = []
        PHAsset.albumReads = 0
        PHPhotoLibrary.permission = .denied
        let library = PhotoLibrary()
        PHPhotoLibrary.permission = .limited
        await inbox.receive(link, store: store, library: library, present: false)
        XCTAssertTrue(store.projects.isEmpty)
        await inbox.connect(folder, store: store, library: library)
        XCTAssertEqual(PHAsset.batches, [["first", "photo", "second"]])
        XCTAssertEqual(PHAsset.albumReads, 0)
        let initial = try XCTUnwrap(store.projects.first)
        XCTAssertEqual(initial.id, id)
        XCTAssertEqual(initial.timelineDuration.seconds, 7)
        XCTAssertEqual(initial.overlayList.first?.timelineStart.seconds, 2)
        XCTAssertEqual(initial.overlayList.first?.duration.seconds, 1)
        let local = store.url(for: id)
        let original = try Data(contentsOf: local)
        try write(2, missing: true)
        await inbox.refresh(store: store, library: library)
        XCTAssertEqual(try Data(contentsOf: local), original)
        var manual = initial
        manual.cuts[0].isDeleted = true
        XCTAssertTrue(store.save(manual, undo: [initial]))
        let edited = try Data(contentsOf: local)
        let history = local.deletingPathExtension().appendingPathExtension("undo")
        let before = try Data(contentsOf: history)
        try write(3)
        let reopened = ProjectStore(directory: store.directory)
        defer { reopened.creator.disconnect() }
        XCTAssertTrue(reopened.creator.connected)
        await reopened.creator.refresh(store: reopened, library: library)
        await reopened.creator.receive(link, store: reopened, library: library, present: false)
        XCTAssertEqual(reopened.creator.requested, id)
        XCTAssertEqual(reopened.projects.count, 1)
        XCTAssertEqual(try Data(contentsOf: local), edited)
        XCTAssertEqual(try Data(contentsOf: history), before)
        XCTAssertEqual(reopened.history(for: manual)?.undo.first?.cuts, initial.cuts)
        XCTAssertEqual(PHAsset.albumReads, 0)
        XCTAssertEqual(PHAsset.batches, [["first", "photo", "second"], ["first", "photo", "missing"]])
        reopened.creator.disconnect()
        XCTAssertFalse(reopened.creator.connected)
        XCTAssertEqual(try Data(contentsOf: local), edited)
    }

    @MainActor func testVideoIDsOnlyAndLazyAlbum() async throws {
        PHAsset.batches = []
        PHAsset.albumReads = 0
        PHPhotoLibrary.permission = .denied
        try await ScopeCheck.main()
    }
}

import AVFoundation
extension CreatorDeviceTests {
    @MainActor func testPermissionRetryPickerAndRedoPreservation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ProjectStore(directory: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let inbox = store.creator
        defer { inbox.disconnect() }
        let id = UUID()
        let url = dir.appendingPathComponent(id.uuidString + ".bokkicreator")
        func write(_ revision: Int) throws {
            let item: [String: Any] = ["localIdentifier": "first", "kind": "video", "capturedAt": 1, "duration": 3, "role": "primary"]
            try JSONSerialization.data(withJSONObject: ["version": 1, "id": id.uuidString, "name": "Retry", "updatedAt": revision, "assets": [item]]).write(to: url, options: .atomic)
        }
        try write(1)
        PHAsset.albumReads = 0
        PHPhotoLibrary.permission = .denied
        let library = PhotoLibrary()
        let previousPicker = inbox.pickerVersion
        await inbox.receive(url, store: store, library: library, present: false)
        XCTAssertFalse(inbox.acceptsPicker(previousPicker))
        XCTAssertTrue(inbox.needsPhotos)
        XCTAssertTrue(store.projects.isEmpty)
        PHPhotoLibrary.permission = .limited
        await inbox.refresh(store: store, library: library, manual: true)
        XCTAssertFalse(inbox.needsPhotos)
        let initial = try XCTUnwrap(store.projects.first)
        var next = initial
        next.cuts[0].isDeleted = true
        XCTAssertTrue(store.save(initial, redo: [next]))
        try write(2)
        await inbox.receive(url, store: store, library: library, present: false)
        XCTAssertEqual(store.history(for: initial)?.redo.first?.cuts, next.cuts)
        XCTAssertEqual(store.projects.first, initial)
        XCTAssertEqual(PHAsset.albumReads, 0)
    }

    func testCreatorPartialEditAndOverlayMovie() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = try ScopeCheck.project(["first","photo"])
        var refs: [String: ClipRef] = [:]
        for item in doc.assets {
            let photo = item.kind == .photo
            let key = item.localIdentifier
            let file = dir.appendingPathComponent(key + ".mov")
            let canvas = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            canvas.setFillColor(red: photo ? 1 : 0, green: 0, blue: photo ? 0 : 1, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            try await StillMovie.write(XCTUnwrap(canvas.makeImage()), seconds: 3, fps: 30, preserveAlpha: false, to: file)
            refs[key] = ClipRef(assetIdentifier: (photo ? ClipRef.creatorPhotoPrefix : "") + key, filename: file.lastPathComponent,
                               creationDate: nil, pixelWidth: 256, pixelHeight: 256, duration: RationalTime(value: 3, timescale: 1))
        }
        var project = try doc.assemble(refs, photos: true)
        let part = try project.split(atTimeline: CMTime(value: 1, timescale: 2), snap: { _, time in time })
        try project.setDeleted(true, cutID: part.left)
        let reopened = try EditProject.decode(project.jsonData())
        let plan = try reopened.editPlan(source: { SourceRef(url: dir.appendingPathComponent($0.filename)) })
        let layer = try XCTUnwrap(plan.overlays.first)
        XCTAssertEqual(layer.outputStart.seconds, 0.5, accuracy: 0.001)
        XCTAssertEqual(layer.duration.seconds, 1, accuracy: 0.001)
        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        let output = dir.appendingPathComponent("saved.mov")
        let export = try await CutExporter.exportVerified(plan: prepared.plan, destination: output,
            options: ExportOptions(conformJoins: true), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(export.report.ok, "\(export.report.failures)")
        let grid = try await FrameGrid.load(output)
        XCTAssertEqual(grid.count, 75)
        XCTAssertEqual(grid.end.seconds, 2.5, accuracy: 0.01)
        // A correct edit plan and duration do not guarantee the photo was rendered.
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        for index in [9, 15, 44, 45, 60] {
            let frame = try await frames.image(at: CMTime(value: Int64(index), timescale: 30)).image
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            bitmap.draw(frame, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            let bytes = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
            var red = 0
            for y in 0..<64 {
                for x in 0..<64 {
                    let pixel = y * bitmap.bytesPerRow + x * 4
                    if bytes[pixel] > 160 && bytes[pixel + 2] < 90 { red += 1 }
                }
            }
            XCTAssertEqual(red > 16, (15..<45).contains(index), "frame \(index), red pixels \(red)")
        }
    }
}

import Observation
import SwiftUI

extension CreatorDeviceTests {
    @MainActor func testCancelAndRetryWithNarrowCreatorPanel() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ProjectStore(directory: dir)
        let inbox = store.creator
        defer { inbox.disconnect(); try? FileManager.default.removeItem(at: dir) }
        PHPhotoLibrary.permission = .authorized
        PHAsset.albumReads = 0
        let library = PhotoLibrary()
        let id = UUID()
        let file = dir.appendingPathComponent(id.uuidString + ".bokkicreator")
        let shot: [String: Any] = ["localIdentifier": "first", "kind": "video", "role": "primary", "capturedAt": 1, "duration": 3]
        try JSONSerialization.data(withJSONObject: ["version":1, "id":id.uuidString, "name":"방콕 여행",
                                                       "updatedAt":1, "assets":[shot]]).write(to: file)
        withObservationTracking {
            _ = inbox.busy
        } onChange: {
            Task { @MainActor in inbox.cancelImport() }
        }
        await inbox.receive(file, store: store, library: library, present: false)
        XCTAssertFalse(inbox.busy)
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertNil(inbox.requested)
        await inbox.receive(file, store: store, library: library, present: false)
        XCTAssertEqual(inbox.requested, id)
        XCTAssertEqual(store.projects.first?.id, id)
        let panel = CreatorPanel(store: store, library: library, onOpen: { _ in })
        let host = UIHostingController(rootView: panel.environment(\.dynamicTypeSize, .xLarge))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = try XCTUnwrap(scene.windows.first(where: { $0.isKeyWindow }))
        let previous = window.rootViewController
        let container = UIViewController()
        window.rootViewController = container
        defer { window.rootViewController = previous }
        container.addChild(host)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        container.view.layoutIfNeeded()
        let full = container.view.bounds.size
        let narrow = CGSize(width: min(375, full.width), height: full.height)
        for size in [narrow, full] {
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            let bounds = host.view.bounds
            XCTAssertEqual(bounds.size, size)
            XCTAssertGreaterThan(bounds.width, 0)
            if size == narrow { XCTAssertLessThanOrEqual(bounds.width, 375) }
            let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: bounds, afterScreenUpdates: true))
            }
            let shotView = XCTAttachment(image: image)
            shotView.name = "CreatorPanel-Synthetic-\(Int(bounds.width))"
            shotView.lifetime = .keepAlways
            add(shotView)
        }
        XCTAssertEqual(PHAsset.albumReads, 0)
    }
}
