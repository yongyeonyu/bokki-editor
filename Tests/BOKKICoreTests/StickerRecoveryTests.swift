import AVFoundation
import XCTest
@testable import BOKKICore

final class StickerRecoveryTests: XCTestCase {
    private func time(_ tenths: Int64) -> CMTime { CMTime(value: tenths, timescale: 10) }
    private func media(_ file: String, sticker: Bool = false) -> ClipRef {
        ClipRef(assetIdentifier: (sticker ? ClipRef.imagePrefix : "") + file, filename: file, creationDate: nil,
                pixelWidth: 256, pixelHeight: 256, duration: RationalTime(time(30)))
    }
    private var ding: AudioClip {
        AudioClip(fileName: "sfx-ding.m4a", displayName: "Ding", start: RationalTime(.zero),
                  end: RationalTime(time(10)), timelineStart: RationalTime(.zero))
    }

    func testShortCutAndFailedPairLeaveNoStrayLayer() throws {
        var project = EditProject(name: "Sticker")
        project.addClip(media("blue.mov"))
        let sticker = media("sticker.mov", sticker: true)
        let start = time(27)
        try project.addSticker(sticker, atTimeline: start, sound: ding)
        XCTAssertEqual(project.audioList.first?.timelineEnd, time(30))
        XCTAssertEqual(project.overlayList.first?.timelineEnd, time(30))
        XCTAssertEqual(project.audioList.first?.resolvedKind, .effect)
        for _ in 1..<EditProject.audioLanes {
            var sound = ding
            sound.timelineStart = RationalTime(start)
            try project.addAudio(sound)
        }
        let before = project
        XCTAssertThrowsError(try project.addSticker(media("new.mov", sticker: true), atTimeline: start, sound: ding))
        XCTAssertEqual(project, before)
        try project.addSticker(sticker, atTimeline: start)
        XCTAssertEqual(project.overlayList.count, 2)
        XCTAssertEqual(project.audioList.count, EditProject.audioLanes)
        XCTAssertThrowsError(try project.addSticker(sticker, atTimeline: time(30)))
        try project.setDeleted(true, cutID: project.cuts[0].id)
        XCTAssertThrowsError(try project.addSticker(sticker, atTimeline: time(10)))
    }

    func testProposedRecoveryCountsOnlyWhatOverlapsTheSelection() throws {
        var project = EditProject(name: "Selection")
        project.addClip(media("blue.mov"))
        let id = project.cuts[0].id
        try project.addSticker(media("heart.mov", sticker: true), atTimeline: time(5), sound: ding)
        _ = try project.addSubtitle(text: "Hello", atTimeline: time(10), length: time(10))
        try project.setDeleted(true, cutID: id)
        let before = project
        func layers(_ start: Int64, _ end: Int64) -> [Int] {
            let result = project.layersForRestoration(id, in: CMTimeRange(start: time(start), end: time(end)))
            return [result.pictures, result.sounds, result.captions]
        }
        XCTAssertEqual(layers(0, 5), [0, 0, 0])
        XCTAssertEqual(layers(5, 10), [1, 1, 0])
        XCTAssertEqual(layers(10, 15), [1, 1, 1])
        // A manually placed caption stays on its timeline even if its start is deleted.
        XCTAssertEqual(layers(15, 20), [1, 0, 1])
        var manual = project
        try manual.restoreScene(id, in: CMTimeRange(start: time(15), end: time(20)))
        XCTAssertEqual(manual.keptSubtitleCues.count, 1)
        XCTAssertEqual(manual.keptSubtitleCues.first?.end.cmTime, time(5))
        XCTAssertEqual(project, before)
        // An older anchored caption follows its source frame instead.
        let sourceID = project.cuts[0].clipID
        project.subtitles?[0].anchorClipID = sourceID
        project.subtitles?[0].anchorSource = RationalTime(time(10))
        XCTAssertEqual(layers(10, 15), [1, 1, 1])
        XCTAssertEqual(layers(15, 20), [1, 0, 0])
        try project.restoreScene(id, in: CMTimeRange(start: time(15), end: time(20)))
        XCTAssertTrue(project.keptSubtitleCues.isEmpty)
    }

    func testFinalierReportsLayerLimitsAndKeepsTheCutSourcesAndCaptions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let map = media("map.mov", sticker: true), video = media("camera.mov")
        var project = EditProject(name: "Tour")
        project.addClip(map)
        project.addClip(video)
        XCTAssertTrue(FinalierExport.editNotes(project).isEmpty)
        let cutID = project.cuts[0].id
        try project.addSticker(media("private.mov", sticker: true), atTimeline: time(30), sound: ding)
        _ = try project.addSubtitle(text: "Walk", atTimeline: time(35), length: time(10))
        try project.setDeleted(true, cutID: cutID)
        project.cuts[1].isMuted = true
        let notes = FinalierExport.editNotes(project)
        XCTAssertTrue(notes.contains { $0.contains(tr("1 deleted", "지운 구간 1개")) })
        for phrase in [tr("overlays (1)", "겹친 화면 1개"), tr("added sounds (1)", "추가한 소리 1개"), tr("mute", "음소거")] {
            XCTAssertTrue(notes.contains { $0.contains(phrase) }, "\(phrase) missing from \(notes)")
        }
        let builder = try FinalierExport.Builder(parent: root, name: project.name)
        let sources = try FinalierExport.sourcesForPackage(project).map { clip -> FinalierExport.Source in
            let file = try builder.mediaURL(clipID: clip.id, fileName: clip.filename)
            try Data(repeating: 8, count: 2048).write(to: file)
            return .init(clipID: clip.id, fileName: clip.filename, fpsNumerator: 30, fpsDenominator: 1,
                         frameCount: 90, width: 256, height: 256)
        }
        XCTAssertEqual(Set(sources.map(\.clipID)), [map.id, video.id])
        let written = try builder.finish(project: project, sources: sources, appBuild: "bokki-test")
        XCTAssertEqual(written.notes, notes)
        let received = try FinalierImport.read(written.packageURL)
        XCTAssertEqual(Set(received.media.map(\.fileName)), [map.filename, video.filename])
        XCTAssertEqual(received.clips.map(\.isDeleted), [true, false])
        XCTAssertEqual(received.subtitles.map(\.text), ["Walk"])
        XCTAssertEqual(received.subtitles.first?.startFrame, 105)
        let refs = [map.id: map, video.id: video]
        var reopened = FinalierImport.project(from: received, refs: refs)
        XCTAssertTrue(reopened.overlayList.isEmpty)
        XCTAssertTrue(reopened.audioList.isEmpty)
        XCTAssertEqual(reopened.keptSubtitleCues.first?.start.cmTime, time(5))
        let removed = try XCTUnwrap(reopened.cuts.first?.id)
        try reopened.restoreScene(removed)
        XCTAssertEqual(reopened.keptSubtitleCues.first?.start.cmTime, time(35))
    }

    func testOnlyAStalledStillGetsOneFreshWriter() async throws {
        var attempts = 0
        try await StillMovie.retryStalledPicture {
            attempts += 1
            if attempts == 1 { throw StillMovie.InputStall() }
        }
        XCTAssertEqual(attempts, 2)

        attempts = 0
        do {
            try await StillMovie.retryStalledPicture {
                attempts += 1
                throw StillMovie.InputStall()
            }
            XCTFail("A second stall must reach the caller")
        } catch is StillMovie.InputStall { }
        XCTAssertEqual(attempts, 2)

        attempts = 0
        do {
            try await StillMovie.retryStalledPicture {
                attempts += 1
                throw CocoaError(.fileWriteOutOfSpace)
            }
            XCTFail("A disk failure must reach the caller")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
        XCTAssertEqual(attempts, 1)

        let cancelled = Task {
            var started = 0
            do {
                try await StillMovie.retryStalledPicture {
                    started += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw StillMovie.InputStall()
                }
                XCTFail("Cancellation must stop the retry")
            } catch is CancellationError { }
            return started
        }
        let count = try await cancelled.value
        XCTAssertEqual(count, 1)
    }

    func testFullStickerMovieAndCancelledWriteLeaveNoPartialFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sticker.mov")
        let context = try XCTUnwrap(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: 512, height: 512))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 128, y: 128, width: 256, height: 256))
        let image = try XCTUnwrap(context.makeImage())
        let write = Task { try await StillMovie.write(image, seconds: 3600, fps: 30, to: url) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        defer { write.cancel() }
        while try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let staged = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(staged.contains { $0.hasPrefix("photo-") })
        write.cancel()
        do {
            try await write.value
            XCTFail("Cancelled write published a file")
        }
        catch is CancellationError { }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        try await StillMovie.write(image, seconds: 60, to: url)
        let grid = try await FrameGrid.load(url)
        XCTAssertEqual(grid.count, 60)
        XCTAssertEqual(grid.end, CMTime(value: 60, timescale: 1))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["sticker.mov"])
    }

    func testReopenedPartialRestoreRendersTransparencyAndCorrectSoundSlice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sound = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Sources/Resources/SFX/sfx-ding.m4a")
        let blue = root.appendingPathComponent("blue.mov")
        let sticker = root.appendingPathComponent("sticker.mov")
        for transparent in [false, true] {
            let info: CGImageAlphaInfo = transparent ? .premultipliedLast : .noneSkipLast
            let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue))
            let whole = CGRect(x: 0, y: 0, width: 256, height: 256)
            context.clear(whole)
            context.setFillColor(red: transparent ? 1 : 0, green: 0, blue: transparent ? 0 : 1, alpha: 1)
            context.fill(transparent ? whole.insetBy(dx: 72, dy: 72) : whole)
            try await StillMovie.write(XCTUnwrap(context.makeImage()), seconds: 3, fps: transparent ? 1 : 30, to: transparent ? sticker : blue)
        }
        var project = EditProject(name: "Sticker")
        project.addClip(media("blue.mov"))
        _ = try project.split(atTimeline: time(10), snap: { _, t in t })
        let middle = try project.split(atTimeline: time(20), snap: { _, t in t }).left
        try project.addSticker(media("sticker.mov", sticker: true), atTimeline: time(10), sound: ding)
        func plan(_ p: EditProject) throws -> EditPlan {
            try p.editPlan(source: { SourceRef(url: $0.filename == "blue.mov" ? blue : sticker) },
                           audioFile: { _ in SourceRef(url: sound) })
        }
        try project.setDeleted(true, cutID: middle)
        XCTAssertTrue(try plan(project).audio.isEmpty)
        XCTAssertTrue(try plan(project).overlays.isEmpty)
        project = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        try project.restoreScene(middle, in: CMTimeRange(start: time(12), end: time(18)))
        let restored = try plan(project)
        XCTAssertEqual(restored.audio.count, 1)
        XCTAssertEqual(restored.overlays.count, 1)
        let effect = try XCTUnwrap(restored.audio.first)
        let overlay = try XCTUnwrap(restored.overlays.first)
        XCTAssertEqual(effect.start.cmTime, time(2))
        XCTAssertEqual(effect.end.cmTime, time(8))
        XCTAssertEqual(effect.outputStart.cmTime, time(10))
        XCTAssertEqual(overlay.start.cmTime, effect.start.cmTime)
        XCTAssertEqual(overlay.end.cmTime, effect.end.cmTime)
        XCTAssertEqual(overlay.outputStart.cmTime, effect.outputStart.cmTime)
        let movie = root.appendingPathComponent("restored.mov")
        let mixed = root.appendingPathComponent("mixed.mov")
        let prepared = try await DissolvePlan.prepare(restored)
        defer { prepared.cleanup() }
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: movie,
            options: ExportOptions(conformJoins: true), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, "\(report.failures)")
        let result = try await AudioMix.apply(exported: movie, audio: restored.audio, to: mixed)
        XCTAssertTrue(result.mixed)
        let audio = try await AudioMix.verify(original: movie, mixed: mixed, audio: restored.audio)
        XCTAssertTrue(audio.ok, "\(audio.failures)")
        let grid = try await FrameGrid.load(mixed)
        XCTAssertEqual(grid.end.seconds, 2.6, accuracy: 0.002)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: mixed))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for point: Int64 in [8, 11, 15, 17] {
            let image = try await generator.image(at: time(point)).image
            let rgb = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            rgb.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 256))
            let pixels = try XCTUnwrap(rgb.data).assumingMemoryBound(to: UInt8.self)
            let center = (128 * 256 + 128) * 4
            let red = point == 11 || point == 15
            XCTAssertGreaterThan(pixels[center + (red ? 0 : 2)], 170, "center at \(point)")
            XCTAssertGreaterThan(pixels[center + 32 * 4 + 2], 170, "transparent margin at \(point)")
        }
    }
}
