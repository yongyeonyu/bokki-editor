import AVFoundation
import XCTest
@testable import BOKKICore

final class SceneInsertionTests: XCTestCase {
    private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
    private func clip(_ name: String, _ seconds: Double) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 720, pixelHeight: 1280,
                duration: RationalTime(t(seconds)))
    }
    private func decorated() throws -> EditProject {
        var p = EditProject(name: "Island")
        p.addClip(clip("base", 6))
        let sound = AudioClip(fileName: "pop", displayName: "Pop", start: RationalTime(t(0.25)),
                              end: RationalTime(t(1.25)), timelineStart: RationalTime(t(2)))
        try p.addSticker(clip("arrow", 3), atTimeline: t(2), sound: sound)
        _ = try p.addSubtitle(text: "Beach", atTimeline: t(2), length: t(2))
        return p
    }

    func testSnappedInsertKeepsSourceOffsetsAndCanBeDisabled() throws {
        let original = try decorated()
        var p = original
        try p.insertClip(clip("photo", 3), atTimeline: t(2.49), snap: { _, _ in self.t(2.5) })
        XCTAssertEqual(p.audioList.map(\.start.cmTime), [t(0.25), t(0.75)])
        XCTAssertEqual(p.audioList.map(\.end.cmTime), [t(0.75), t(1.25)])
        XCTAssertEqual(p.audioList.map(\.timelineStart.cmTime), [t(2), t(5.5)])
        XCTAssertEqual(p.overlayList.map(\.start.cmTime), [t(0), t(0.5)])
        XCTAssertEqual(p.overlayList.map(\.timelineEnd), [t(2.5), t(8)])
        XCTAssertEqual(p.resolvedSubtitles().map(\.start), [t(2), t(5.5)])
        XCTAssertEqual(p.resolvedSubtitles().map(\.end), [t(2.5), t(7)])
        XCTAssertEqual(Set(p.audioList.map(\.id)).count, 2)
        XCTAssertEqual(Set(p.overlayList.map(\.id)).count, 2)
        XCTAssertEqual(Set(p.subtitleList.map(\.id)).count, 2)
        let photoID = p.cuts[1].id
        try p.setDeleted(true, cutID: photoID)
        XCTAssertEqual(p.keptSubtitleCues.map(\.start.cmTime), [t(2), t(2.5)])
        XCTAssertEqual(p.keptSubtitleCues.last?.end.cmTime, t(4))
        var fixed = original
        try fixed.insertClip(clip("photo", 3), atTimeline: t(2.5), moveLayers: false, snap: { _, x in x })
        XCTAssertEqual(fixed.audioList, original.audioList)
        XCTAssertEqual(fixed.overlayList, original.overlayList)
        XCTAssertEqual(fixed.subtitleList, original.subtitleList)
    }

    func testAnchoredCaptionAtBoundaryAndTwoInserts() throws {
        var p = try decorated()
        let baseID = p.cuts[0].clipID
        p.subtitles?[0].anchorClipID = baseID
        p.subtitles?[0].anchorSource = RationalTime(t(2))
        try p.insertClip(clip("photo", 3), atTimeline: t(2), snap: { _, x in x })
        try p.insertClip(clip("map", 2), atTimeline: t(5), snap: { _, x in x })
        XCTAssertEqual(p.audioList.map(\.timelineStart.cmTime), [t(7)])
        XCTAssertEqual(p.overlayList.map(\.timelineStart.cmTime), [t(7)])
        XCTAssertEqual(p.resolvedSubtitles().map(\.start), [t(7)])
        try p.insertClip(clip("postcard", 3), atTimeline: t(8), snap: { _, x in x })
        XCTAssertEqual(p.resolvedSubtitles().map(\.start), [t(7), t(11)])
        XCTAssertEqual(p.audioList.map(\.timelineEnd), [t(8)])
        XCTAssertEqual(p.subtitleList.last?.anchorSource?.cmTime, t(3))
    }

    func testFixedTimeUsesVisibleCaptionTimeAndPreservesHiddenAnchors() throws {
        var p = try decorated()
        let base = p.cuts[0].clipID
        p.subtitles?[0].anchorClipID = base
        p.subtitles?[0].anchorSource = RationalTime(t(3)) // changed since the stored fallback at 2
        p.addClip(clip("removed", 3))
        let hidden = p.cuts[1]
        p.subtitles?.append(SubtitleSegment(start: RationalTime(t(6)), end: RationalTime(t(7)), text: "Hidden",
                                            anchorClipID: hidden.clipID, anchorSource: RationalTime(t(0))))
        try p.setDeleted(true, cutID: hidden.id)
        let before = p
        try p.insertClip(clip("photo", 3), atTimeline: t(1), moveLayers: false, snap: { _, x in x })
        var reopened = try EditProject.decode(p.jsonData())
        XCTAssertEqual(reopened.resolvedSubtitles().map(\.start), [t(3)])
        XCTAssertEqual(reopened.resolvedSubtitles().map(\.end), [t(5)])
        XCTAssertEqual(reopened.audioList, before.audioList)
        XCTAssertEqual(reopened.overlayList, before.overlayList)
        XCTAssertEqual(reopened.subtitleList.last?.anchorClipID, hidden.clipID)
        try reopened.setDeleted(false, cutID: hidden.id)
        XCTAssertEqual(reopened.resolvedSubtitles().map(\.start), [t(3), t(9)])
    }

    func testInsertingAtDissolveStartResumesStickerSoundAndCaptionTogether() throws {
        var p = try decorated()
        let pair = try p.split(atTimeline: t(3.5), snap: { _, x in x })
        try p.setTransition(1, afterCutID: pair.left)
        let at = p.timelineStart(ofCutAt: 1)
        XCTAssertEqual(at, t(2.5))
        try p.insertClip(clip("photo", 3), atTimeline: at, snap: { _, x in x })
        XCTAssertEqual(p.timelineStarts(), [t(0), at, at + t(3)])
        XCTAssertEqual(p.keptDuration, t(8))
        XCTAssertEqual(p.overlayList.map(\.timelineStart.cmTime), [t(2), t(5.5)])
        XCTAssertEqual(p.audioList.map(\.timelineStart.cmTime), [t(2), t(5.5)])
        XCTAssertEqual(p.resolvedSubtitles().map(\.start), [t(2), t(5.5)])
        try p.setDeleted(true, cutID: p.cuts[1].id)
        XCTAssertEqual(p.keptDuration, t(5))
        XCTAssertEqual(p.keptSubtitleCues.last?.end.cmTime, t(4))
    }

    func testResumeFollowsShortenedDissolveInsideOverlap() throws {
        var p = try decorated()
        let pair = try p.split(atTimeline: t(3.5), snap: { _, x in x })
        try p.setTransition(1, afterCutID: pair.left)
        let before = p.keptDuration
        try p.insertClip(clip("photo", 3), atTimeline: t(2.75), snap: { _, x in x })
        let resume = p.timelineStart(ofCutAt: 3)
        XCTAssertLessThan(p.dissolveLength(afterCutAt: 0), t(1))
        XCTAssertEqual(resume, t(2.75) + (p.keptDuration - before))
        XCTAssertEqual(p.cuts[3].start.cmTime, t(3.75))
        XCTAssertEqual(p.overlayList.last?.timelineStart.cmTime, resume)
        XCTAssertEqual(p.audioList.last?.timelineStart.cmTime, resume)
        XCTAssertEqual(p.audioList.last?.start.cmTime, t(1))
        XCTAssertEqual(p.resolvedSubtitles().last?.start, resume)
    }

    func testInsertionInsideGapAndAtFollowingFramePreservesBothSides() throws {
        var p = EditProject(name: "Gap")
        p.addClip(clip("a", 2))
        p.addClip(clip("b", 2))
        let b = p.cuts[1].id
        try p.setGap(beforeCutID: b, length: t(2))
        _ = try p.addSubtitle(text: "Next", atTimeline: t(4), length: t(1))
        try p.insertClip(clip("photo", 3), atTimeline: t(3), snap: { _, x in x })
        XCTAssertEqual(p.timelineStarts(), [t(0), t(3), t(7)])
        try p.insertClip(clip("map", 2), atTimeline: t(7), snap: { _, x in x })
        XCTAssertEqual(p.timelineStarts(), [t(0), t(3), t(7), t(9)])
        XCTAssertEqual(p.resolvedSubtitles().first?.start, t(9))
    }

    func testTravelMovieAndPackageAfterAddingMapToDecoratedPhoto() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Sources/Resources")
        let files = [resources.appendingPathComponent("Samples/sample-1.mp4"),
                     resources.appendingPathComponent("Samples/sample-2.mp4"),
                     root.appendingPathComponent("photo.mov"), root.appendingPathComponent("map.mov"),
                     root.appendingPathComponent("marker.mov")]
        let sound = resources.appendingPathComponent("SFX/sfx-ding.m4a")
        let source = AVAssetImageGenerator(asset: AVURLAsset(url: files[0]))
        source.appliesPreferredTrackTransform = true
        let frame = try await source.image(at: t(2.5)).image
        try await StillMovie.write(frame, seconds: 3, fps: 30, preserveAlpha: false, to: files[2])
        // An offline cyan card gives both map boundaries an unambiguous pixel value.
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 360, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: 360, height: 640)
        canvas.setFillColor(red: 0, green: 1, blue: 1, alpha: 1)
        canvas.fill(bounds)
        try await StillMovie.write(XCTUnwrap(canvas.makeImage()), seconds: 2, fps: 30, preserveAlpha: false, to: files[3])
        let mapTracks = try await AVURLAsset(url: files[3]).loadTracks(withMediaType: .video)
        let formats = try await XCTUnwrap(mapTracks.first).load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(formats.first)), kCMVideoCodecType_H264)
        canvas.clear(bounds)
        canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        canvas.fill(bounds.insetBy(dx: 80, dy: 200))
        try await StillMovie.write(XCTUnwrap(canvas.makeImage()), seconds: 3, fps: 1, to: files[4])
        var refs = [ClipRef](), grids = [FrameGrid]()
        for (index, file) in files.enumerated() {
            let grid = try await FrameGrid.load(file)
            grids.append(grid)
            let name = file.lastPathComponent
            refs.append(ClipRef(assetIdentifier: index < 2 ? "bokki-sample:v1:\(index+1)" : ClipRef.imagePrefix + name,
                                filename: name, creationDate: nil, pixelWidth: index < 3 ? 720 : 360,
                                pixelHeight: index < 3 ? 1280 : 640, duration: RationalTime(grid.end)))
        }
        var p = EditProject(name: "Trip")
        p.addClip(refs[0])
        p.addClip(refs[1])
        let first = try p.split(atTimeline: t(1), snap: { _, x in x }).left
        try p.setDeleted(true, cutID: first)
        let at = grids[0].end
        try p.insertClip(refs[2], atTimeline: at, snap: { _, x in x })
        let ding = AudioClip(fileName: sound.lastPathComponent, displayName: "Ding", start: RationalTime(.zero),
                             end: RationalTime(t(1)), timelineStart: RationalTime(.zero))
        try p.addSticker(refs[4], atTimeline: at + t(0.5), sound: ding)
        _ = try p.addSubtitle(text: "JEJU", atTimeline: at + t(0.5), length: t(1))
        p.subtitles?[0].style = SubtitleStyle(size: 0.08, bold: true, color: "#00FF00")
        try p.insertClip(refs[3], atTimeline: at, snap: { _, x in x })
        let reopened = try EditProject.decode(p.jsonData())
        let urls = Dictionary(uniqueKeysWithValues: zip(refs.map(\.id), files))
        let plan = try reopened.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: urls[$0.id]) },
                                         audioFile: { _ in SourceRef(url: sound) })
        let photoStart = at + t(1) // one second removed, two seconds inserted
        let cue = photoStart + t(0.5)
        XCTAssertEqual(plan.segments.map(\.source.url), [files[0], files[3], files[2], files[1]])
        XCTAssertEqual(plan.audio.first?.outputStart.cmTime, cue)
        XCTAssertEqual(plan.overlays.first?.outputStart.cmTime, cue)
        XCTAssertEqual(plan.subtitles.first?.start.cmTime, cue)
        let builder = try FinalierExport.Builder(parent: root, name: p.name)
        var media = [FinalierExport.Source]()
        for clip in FinalierExport.sourcesForPackage(reopened) {
            let i = try XCTUnwrap(refs.firstIndex(where: { $0.id == clip.id }))
            let file = try builder.mediaURL(clipID: clip.id, fileName: clip.filename)
            try FileManager.default.copyItem(at: files[i], to: file)
            media.append(.init(clipID: clip.id, fileName: clip.filename, fpsNumerator: i < 2 ? 24 : 30, fpsDenominator: 1,
                               frameCount: grids[i].times.count, width: clip.pixelWidth, height: clip.pixelHeight))
        }
        let package = try builder.finish(project: reopened, sources: media, appBuild: "bokki-test")
        let loaded = try FinalierImport.read(package.packageURL)
        XCTAssertEqual(loaded.media.count, 4)
        XCTAssertEqual(loaded.clips.map(\.isDeleted), [true, false, false, false, false])
        for item in loaded.media {
            let file = try XCTUnwrap(item.fileURL)
            XCTAssertTrue(FileManager.default.contentsEqual(atPath: file.path, andPath: try XCTUnwrap(urls[item.mediaID]).path))
        }
        var imported = FinalierImport.project(from: loaded, refs: Dictionary(uniqueKeysWithValues: refs.map { ($0.id, $0) }))
        XCTAssertEqual(imported.keptSubtitleCues.first?.start.cmTime, cue)
        let removed = imported.cuts[0].id
        try imported.restoreScene(removed)
        XCTAssertEqual(imported.keptSubtitleCues.first?.start.cmTime, cue + t(1))
        XCTAssertNotNil(imported.subtitleList.first?.anchorSource)
        try imported.insertClip(clip("another photo", 3), atTimeline: t(0), moveLayers: false, snap: { _, x in x })
        XCTAssertEqual(imported.keptSubtitleCues.first?.start.cmTime, cue + t(1))
        XCTAssertEqual(imported.keptSubtitleCues.first?.end.cmTime, cue + t(2))
        let prepared = try await DissolvePlan.prepare(plan, burnSubtitles: true)
        defer { prepared.cleanup() }
        let movie = root.appendingPathComponent("render.mov"), mixed = root.appendingPathComponent("trip.mov")
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: movie,
            options: ExportOptions(conformJoins: true), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, "\(report.failures)")
        _ = try await AudioMix.apply(exported: movie, audio: plan.audio, to: mixed)
        let verification = try await AudioMix.verify(original: movie, mixed: mixed, audio: plan.audio)
        XCTAssertTrue(verification.ok, "\(verification.failures)")
        let grid = try await FrameGrid.load(mixed)
        XCTAssertEqual(grid.end.seconds, (photoStart + t(3) + grids[1].end).seconds, accuracy: 1.0 / 24)
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: mixed))
        reader.appliesPreferredTrackTransform = true
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        for offset in [-2.25, -1.75, -0.25, 0.25, 0.75, 1.75, 2.75, 3.25] {
            let image = try await reader.image(at: photoStart + t(offset)).image
            canvas.draw(image, in: bounds)
            let rgb = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
            let mid = 320 * canvas.bytesPerRow + 180 * 4
            XCTAssertEqual(rgb[mid] < 60 && rgb[mid+1] > 190 && rgb[mid+2] > 190, (-2..<0).contains(offset), "map \(offset)")
            XCTAssertEqual(rgb[mid] > 195 && rgb[mid+1] < 50 && rgb[mid+2] < 50, (0.5..<3).contains(offset), "sticker \(offset)")
            var green = 0
            for y in 0..<640 where y < 125 || y > 515 {
                for x in 80..<280 {
                    let j = y * canvas.bytesPerRow + x * 4
                    if rgb[j+1] > 175 && rgb[j] < 90 && rgb[j+2] < 90 { green += 1 }
                }
            }
            XCTAssertEqual(green > 90, (0.5..<1.5).contains(offset), "caption \(offset), pixels \(green)")
        }
    }
}
