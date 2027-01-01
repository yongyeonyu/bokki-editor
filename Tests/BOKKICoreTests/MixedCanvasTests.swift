import AVFoundation
import XCTest
@testable import BOKKICore

final class MixedCanvasTests: XCTestCase {
    let wide = CGSize(width: 1280, height: 720)
    let tall = CGSize(width: 360, height: 640)
    func clip(_ name: String, size: CGSize, seconds: Int64 = 1) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: Int(size.width),
                pixelHeight: Int(size.height), duration: RationalTime(CMTime(value: seconds, timescale: 1)))
    }

    func testGuideSkipsDeletedAndGroupsSplitCutsWithOverrides() throws {
        var p = EditProject(name: "Frame")
        let a = clip("a", size: wide, seconds: 4), b = clip("b", size: tall), c = clip("c", size: tall)
        p.addClip(a)
        p.addClip(b)
        p.addClip(c)
        let first = try p.split(atTimeline: CMTime(value: 1, timescale: 1), snap: { _, t in t })
        try p.setDeleted(true, cutID: first.left)
        _ = try p.split(atTimeline: CMTime(value: 2, timescale: 1), snap: { _, t in t })
        try p.setDeleted(true, cutID: XCTUnwrap(p.cuts.last?.id))
        p.setClipFill(clipID: b.id, fill: false)
        let guides = p.frameGuides(target: CGSize(width: 720, height: 720), fill: true, overrides: p.clipFills!) {
            $0 == a.id ? self.wide : self.tall
        }
        XCTAssertEqual(guides.map(\.id), [a.id, b.id])
        XCTAssertEqual(guides[0].cut.start.seconds, 1)
        XCTAssertEqual(guides.map(\.percent), [44, 44])
        XCTAssertEqual(guides.map(\.axis), [.horizontal, .vertical])
        XCTAssertEqual(guides.map(\.crops), [true, false])
        XCTAssertTrue(p.frameGuides(target: .zero, fill: true, overrides: [:], displaySize: { _ in self.wide }).isEmpty)
    }

    func testGuideMatchesRenderAfterCropAndRotation() throws {
        var p = EditProject(name: "Turn")
        let a = clip("a", size: wide)
        p.addClip(a)
        func guide() throws -> FrameGuide {
            try XCTUnwrap(p.frameGuides(target: tall, fill: true, overrides: [:]) { _ in self.wide }.first)
        }
        XCTAssertEqual(try guide().percent, 68)
        p.setClipAdjust(clipID: a.id, adjust: ClipAdjust(quarterTurns: 1))
        XCTAssertEqual(try guide().percent, 0)
        p.setClipAdjust(clipID: a.id, adjust: ClipAdjust(quarterTurns: 1, isFlipped: true, cropTop: 0.25))
        let g = try guide()
        XCTAssertEqual(g.axis, .vertical)
        XCTAssertEqual(g.percent, 25)
        let drawn = g.sourceRect.applying(g.placement(in: tall))
        XCTAssertEqual(drawn.width, tall.width, accuracy: 0.001)
        XCTAssertEqual(tall.height / drawn.height, 0.75, accuracy: 0.001)
        XCTAssertEqual(drawn.midY, tall.height / 2, accuracy: 0.001)
    }

    func testSharingShortcutUsesWriterHDRRule() async throws {
        let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips")
        for (name, expected) in [("camera-rec709.mov",false), ("camera-hlg-5994.mov",true)] {
            let tracks = try await AVURLAsset(url: clips.appendingPathComponent(name)).loadTracks(withMediaType: .video)
            let formats = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
            XCTAssertEqual(Reencoder.needsTenBit(try XCTUnwrap(formats.first)), expected, name)
        }
    }

    func testRotatedVideoPhotoAndLandscapeExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips")
        let urls = [clips.appendingPathComponent("ui-portrait-rotated.mov"), root.appendingPathComponent("photo.mov"),
                    clips.appendingPathComponent("A1.mov")]
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        canvas.fill(bounds)
        canvas.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        canvas.fill(bounds.insetBy(dx: 70, dy: 0))
        try await StillMovie.write(XCTUnwrap(canvas.makeImage()), seconds: 1, fps: 30, preserveAlpha: false, to: urls[1])
        var p = EditProject(name: "Mixed")
        let a = clip("portrait", size: tall), b = clip(ClipRef.imagePrefix + "photo", size: bounds.size)
        let c = clip("landscape", size: wide)
        for source in [a,b,c] { p.addClip(source) }
        p.setClipFill(clipID: b.id, fill: false)
        p.output = OutputChoice(canvas: .square, preset: .small, fit: .fill, frameRate: nil)
        let saved = try EditProject.decode(p.jsonData())
        let paths = Dictionary(uniqueKeysWithValues: zip([a.id,b.id,c.id], urls))
        let plan = try saved.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: paths[$0.id]) })
        let picture = try await CutExporter.referencePicture(plan: plan)
        XCTAssertEqual(picture?.size, wide)
        let spec = try XCTUnwrap(OutputSpec.make(canvas: .square, preset: .small, fit: .fill, reference: wide))
        let guides = saved.frameGuides(target: spec.size, fill: true, overrides: saved.clipFills!) {
            $0 == a.id ? self.tall : ($0 == b.id ? bounds.size : self.wide)
        }
        XCTAssertEqual(guides.map(\.crops), [true,false,true])
        let movie = root.appendingPathComponent("out.mov")
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: movie,
            options: ExportOptions(conformJoins: true, output: spec), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, "\(report.failures)")
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        reader.appliesPreferredTrackTransform = true
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        let image = try await reader.image(at: CMTime(value: 3, timescale: 2)).image
        XCTAssertEqual(image.width, 480)
        XCTAssertEqual(image.height, 480)
        canvas.draw(image, in: bounds)
        let rgb = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
        let mid = 90 * canvas.bytesPerRow
        XCTAssertLessThan(rgb[10 * canvas.bytesPerRow + 160 * 4 + 1], 30)
        XCTAssertGreaterThan(rgb[mid + 160 * 4 + 1], 180)
        XCTAssertGreaterThan(rgb[mid + 20 * 4], 180)
    }
}

extension MixedCanvasTests {
    func testResetInheritedFillAfterFramingOneSplitCut() throws {
        var project = EditProject(name: "Split")
        let a = clip("a", size: wide, seconds: 4), b = clip("b", size: tall)
        project.addClip(a)
        project.addClip(b)
        let parts = try project.split(atTimeline: CMTime(value: 2, timescale: 1), snap: { _, t in t })
        project.setClipFill(clipID: a.id, fill: true)
        project.setClipFill(clipID: b.id, fill: false)
        let framing = ClipAdjust(angle: 12, zoom: 1.5, offsetX: 0.2)
        project.setFrame(cutID: parts.left, adjust: framing)
        var draft = project.frameOverrides
        let examples = project.frameGuides(target: tall, fill: false, overrides: draft) {
            $0 == a.id ? self.wide : self.tall
        }.filter { $0.percent > 0 }
        let keys = FrameGuide.resetKeys(for: examples)
        XCTAssertEqual(keys, Set([a.id, parts.left, parts.right]))
        XCTAssertTrue(keys.contains { draft[$0] != nil })
        for key in keys { draft[key] = nil }
        project.applyFrameOverrides(draft)
        let saved = try EditProject.decode(project.jsonData())
        XCTAssertNil(saved.pictureFill(for: saved.cuts[0]))
        XCTAssertNil(saved.pictureFill(for: saved.cuts[1]))
        XCTAssertEqual(saved.pictureAdjust(for: saved.cuts[0]), framing)
        XCTAssertEqual(saved.pictureFill(for: saved.cuts[2]), false)
    }

    func testSourceResetPreservesUnchangedCutOverride() {
        var project = EditProject(name: "Frame")
        let source = clip("a", size: wide)
        project.addClip(source)
        project.setClipFill(clipID: source.id, fill: true)
        let id = project.cuts[0].id
        project.setFrame(cutID: id, adjust: ClipAdjust(), fill: false)
        project.applyFrameOverrides([id: false])
        XCTAssertEqual(project.frameOverrides, [id: false])
    }

    func testFinalierWarnsForFitOrFillAlone() {
        var project = EditProject(name: "Transfer")
        let source = clip("a", size: wide)
        project.addClip(source)
        XCTAssertTrue(FinalierExport.editNotes(project).isEmpty)
        for fill in [false, true] {
            project.setClipFill(clipID: source.id, fill: fill)
            XCTAssertFalse(FinalierExport.editNotes(project).isEmpty)
            project.setClipFill(clipID: source.id, fill: nil)
            project.setFrame(cutID: project.cuts[0].id, adjust: ClipAdjust(), fill: fill)
            XCTAssertFalse(FinalierExport.editNotes(project).isEmpty)
        }
    }
}
