import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// MP4 is what a TV plays, so the export can write it. It is written by the export itself, not by re-wrapping a
/// finished MOV, and the last test here is why: `Remuxer` on a cut file (one with an edit list) moved a sound packet
/// by 23 ms. The export path is held to the same check as MOV: `CutVerifier` reads the MP4 that would be saved.
final class MP4OutputTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        // …/Tests/BOKKICoreTests/MP4OutputTests.swift → the repo root
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("missing clip \(url.path) — this test needs A1.mov and A2.mov")
        }
        return url
    }

    private func temp(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mp4-output-\(UUID().uuidString).\(ext)")
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }

    private func assertExportsVerifiedAsMP4(_ plan: EditPlan, file: StaticString = #filePath, line: UInt = #line) async throws {
        let out = temp("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: out, container: .mp4, options: ExportOptions(),
                                                                  progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, "the MP4 export must verify like the MOV one:\n" + report.details.joined(separator: "\n"), file: file, line: line)
        let asset = AVURLAsset(url: out)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1, "one picture track", file: file, line: line)
        XCTAssertFalse(audio.isEmpty, "the sound is in the MP4", file: file, line: line)
        // An MP4 (ISO) file says so in its first box; a QuickTime file says "qt  ".
        let head = try FileHandle(forReadingFrom: out).read(upToCount: 12) ?? Data()
        XCTAssertEqual(String(data: head.subdata(in: 4..<8), encoding: .ascii), "ftyp", file: file, line: line)
        XCTAssertNotEqual(String(data: head.subdata(in: 8..<12), encoding: .ascii), "qt  ", "the file is MP4, not QuickTime", file: file, line: line)
    }

    func testDisjointCopyKeepsTimelineAndReportOrder() async throws {
        let source = SourceRef(url: try fixture("A1.mov"))
        let segments = [6.0, 0.0, 9.0, 3.0].map {
            CutSegment(source: source, start: r($0), end: r($0 + 1.5))
        }
        let out = temp("mov")
        defer { try? FileManager.default.removeItem(at: out) }
        var options = ExportOptions()
        options.copyOnly = true
        let result = try await CutExporter.exportVerified(plan: EditPlan(segments: segments), destination: out,
                                                           options: options, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(result.report.ok)
        let indices = result.report.findings.compactMap(\.segment)
        XCTAssertEqual(indices, indices.sorted())
        XCTAssertEqual(Set(indices), Set(segments.indices))

        struct SerialProvider: SourceAssetProvider {
            func asset(for source: SourceRef) async throws -> AVAsset {
                try await FileSourceProvider().asset(for: source)
            }
        }
        let serial = try await CutVerifier.verify(plan: EditPlan(segments: segments), output: out,
                                                  options: options, provider: SerialProvider(), progress: { _ in })
        // AAC rounding can vary between decoder instances. Compare the
        // measured peaks against the same tolerance, then compare all other
        // fields, including sample counts, offset notes and segment order.
        func normalized(_ report: VerifyReport) throws -> [VerifyFinding] {
            try report.findings.map { finding in
                var checked = finding
                if let span = finding.text.range(of: #"[0-9][.,][0-9]e[+-][0-9]+"#, options: .regularExpression) {
                    let number = String(finding.text[span]).replacingOccurrences(of: ",", with: ".")
                    let peak = try XCTUnwrap(Float(number))
                    XCTAssertLessThanOrEqual(peak, CutVerifier.pcmTolerance)
                    checked.text.replaceSubrange(span, with: "<peak>")
                }
                return checked
            }
        }
        XCTAssertTrue(serial.ok)
        XCTAssertEqual(try normalized(result.report), try normalized(serial))
    }

    func testACutFromTheMiddleExportsVerifiedAsMP4() async throws {
        let base = try fixture("A1.mov")
        try await assertExportsVerifiedAsMP4(EditPlan(segments: [CutSegment(source: SourceRef(url: base), start: r(1), end: r(4))]))
    }

    func testBokkiCameraMovieRoundTrip() async throws {
        // Short copy of ui-portrait-rotated with explicit BT.709 VUI and container tags.
        let base = try fixture("camera-rec709.mov")
        let camera = temp("mov"), copy = temp("mov"), joined = temp("mov"), rendered = temp("mov")
        defer { for url in [camera, copy, joined, rendered] { try? FileManager.default.removeItem(at: url) } }
        let writer = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: base), presetName: AVAssetExportPresetPassthrough))
        func tag(_ name: String, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + name)
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.value = value as NSString
            return item
        }
        writer.metadata = [tag("com.apple.quicktime.software", "BOKKI CAM 1.0"),
                           tag(BokkiCapture.capture, #"{"lutIdentifier":"shotguide-porto_film","lutIntensity":"0.8"}"#),
                           tag(BokkiCapture.reference, #"{"version":1,"matrix":[1,0,0,0,1,0,0,0,1],"appliedToPixels":true}"#),
                           tag(BokkiCapture.processed, "1")]
        try await writer.export(to: camera, as: .mov)
        func read(_ url: URL) async throws -> BokkiCapture {
            let metadata = try await AVURLAsset(url: url).load(.metadata)
            return await BokkiCapture.read(metadata)
        }
        let expected = try await read(camera)
        XCTAssertTrue(expected.qrProcessed && expected.fromCamera)
        XCTAssertEqual(expected.calibrationApplied, true)
        let grid = try await FrameGrid.load(camera)
        let segment = CutSegment(source: SourceRef(url: camera), start: r(0), end: RationalTime(grid.end))
        let plan = EditPlan(segments: [segment])
        var options = ExportOptions()
        options.copyOnly = true
        options.requireCleanCuts = true
        try await CutExporter.export(plan: plan, destination: copy, options: options) { _ in }
        let copied = try await read(copy)
        XCTAssertEqual(copied, expected)
        let a = try await FormatSignature.read(camera), b = try await FormatSignature.read(copy)
        XCTAssertTrue([a.primaries, a.transfer, a.matrix].allSatisfy { $0.contains("709") })
        XCTAssertNotEqual(a.transform, [1, 0, 0, 1])
        XCTAssertEqual(a.fullRange, b.fullRange)
        XCTAssertEqual(a.transform, b.transform)
        XCTAssertEqual([a.primaries, a.transfer, a.matrix], [b.primaries, b.transfer, b.matrix])
        var other = segment
        other.source = SourceRef(url: base)
        try await CutExporter.export(plan: EditPlan(segments: [segment, other]), destination: joined, options: options) { _ in }
        let merged = try await read(joined)
        XCTAssertFalse(merged.recognized)
        options.forceRender = [0]
        do {
            try await CutExporter.export(plan: plan, destination: rendered, options: options) { _ in }
            XCTFail("Copy only must not enter the encoder")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: rendered.path))
        }
        options.copyOnly = false
        var cut = segment
        cut.start = r(1)
        cut.end = r(2)
        try await CutExporter.export(plan: EditPlan(segments: [cut]), destination: rendered, options: options) { _ in }
        let changed = try await read(rendered)
        XCTAssertEqual(changed, expected)
        let c = try await FormatSignature.read(rendered)
        XCTAssertEqual(a.transform, c.transform)
        XCTAssertEqual([a.primaries, a.transfer, a.matrix], [c.primaries, c.transfer, c.matrix])
    }

    func testCameraRecipeFlagsInMovieFiles() async throws {
        let base = try fixture("camera-rec709.mov")
        func capture(_ url: URL) async throws -> BokkiCapture {
            let items = try await AVURLAsset(url: url).load(.metadata)
            return await BokkiCapture.read(items)
        }
        for applied in [false, true] {
            let original = temp("mov"), copied = temp("mov"), rendered = temp("mov"), mixed = temp("mov")
            defer { for url in [original, copied, rendered, mixed] { try? FileManager.default.removeItem(at: url) } }
            let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: base), presetName: AVAssetExportPresetPassthrough))
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + BokkiCapture.capture)
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.value = #"{"lutIdentifier":"shotguide-golden_years_film","lutIntensity":"0.8","lutScope":"full_frame","lutRecipeVersion":"1","lutApplied":"\#(applied ? "1" : "0")"}"# as NSString
            session.metadata = [item]
            try await session.export(to: original, as: .mov)
            let initial = try await capture(original)
            XCTAssertEqual(initial.lookApplied, applied)
            XCTAssertEqual(initial.recipe != nil, !applied)
            let grid = try await FrameGrid.load(original)
            let whole = CutSegment(source: SourceRef(url: original), start: r(0), end: RationalTime(grid.end))
            var options = ExportOptions()
            options.copyOnly = true
            options.requireCleanCuts = true
            try await CutExporter.export(plan: EditPlan(segments: [whole]), destination: copied, options: options) { _ in }
            let kept = try await capture(copied)
            XCTAssertEqual(kept, initial)
            var other = whole
            other.source = SourceRef(url: base)
            try await CutExporter.export(plan: EditPlan(segments: [whole, other]), destination: mixed, options: options) { _ in }
            let combined = try await capture(mixed)
            XCTAssertFalse(combined.recognized)
            XCTAssertNil(combined.lookApplied)
            options.copyOnly = false
            options.forceRender = [0]
            var part = whole
            part.start = r(1)
            part.end = r(2)
            try await CutExporter.export(plan: EditPlan(segments: [part]), destination: rendered, options: options) { _ in }
            let changed = try await capture(rendered)
            XCTAssertTrue(changed.fromCamera)
            XCTAssertEqual(changed.lookApplied, applied ? true : nil)
            XCTAssertNil(changed.recipe)
        }
    }

    func testSampleLessonExportsOnlySelectedFramesAfterReopening() async throws {
        let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Sources/Resources/Samples")
        var project = EditProject(name: "Sample lesson")
        var grids = [FrameGrid]()
        for n in 1...6 {
            let url = samples.appendingPathComponent("sample-\(n).mp4")
            let grid = try await FrameGrid.load(url)
            grids.append(grid)
            let clip = ClipRef(assetIdentifier: "bokki-sample:v1:\(n)", filename: url.lastPathComponent,
                               creationDate: nil, pixelWidth: 720, pixelHeight: 1280, duration: RationalTime(grid.end))
            try project.insertClip(clip, atTimeline: project.timelineDuration, snap: { _, time in time })
        }
        let first = grids[0]
        XCTAssertEqual(first.times.count, 121)
        let pieces = try project.split(atTimeline: first.times[60], snap: { _, t in first.nearest(t) })
        try project.setDeleted(true, cutID: pieces.right)
        try project.restoreScene(pieces.right, in: CMTimeRange(start: first.times[75], end: first.times[105]))
        let reopened = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened.cuts.filter(\.isDeleted).count, 2)
        let plan = try reopened.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: samples.appendingPathComponent($0.filename)) })
        XCTAssertEqual(plan.segments.count, 7)
        XCTAssertEqual(plan.segments[0].end.cmTime, first.times[60])
        XCTAssertEqual(plan.segments[1].start.cmTime, first.times[75])
        XCTAssertEqual(plan.segments[1].end.cmTime, first.times[105])
        let output = temp("mov")
        defer { try? FileManager.default.removeItem(at: output) }
        let result = try await CutExporter.exportVerified(plan: plan, destination: output, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(result.report.ok, result.report.details.joined(separator: "\n"))
        let saved = try await FrameGrid.load(output)
        XCTAssertEqual(saved.times.count, grids.dropFirst().reduce(90) { $0 + $1.times.count })
        XCTAssertEqual(saved.end.seconds, reopened.keptDuration.seconds, accuracy: 0.001)
        XCTAssertNotNil(saved.audioRange)
    }

    func testTwoVideosJoinedExportVerifiedAsMP4() async throws {
        let a = try fixture("A1.mov"), b = try fixture("A2.mov")
        try await assertExportsVerifiedAsMP4(EditPlan(segments: [
            CutSegment(source: SourceRef(url: a), start: r(0.5), end: r(3)),
            CutSegment(source: SourceRef(url: b), start: r(1), end: r(4)),
        ]))
    }

    /// The route not taken, kept as a record: a whole camera file re-wraps exactly, which is all `Remuxer` is used for.
    func testAWholeCameraFileRewrapsAsMP4PacketForPacket() async throws {
        let movie = try fixture("A1.mov")
        let mp4 = temp("mp4")
        defer { try? FileManager.default.removeItem(at: mp4) }
        try await Remuxer.remux(source: movie, destination: mp4, container: .mp4) { _ in }
        let report = try await Verifier.verify(source: movie, destination: mp4) { _ in }
        XCTAssertTrue(report.ok, report.details.joined(separator: "\n"))
    }
}

extension MP4OutputTests {
    func testStrictCopyMatchesPreflight() async throws {
        let url = try fixture("camera-rec709.mov")
        let grid = try await FrameGrid.load(url)
        let source = SourceRef(url: url)
        var segment = CutSegment(source: source, start: r(0), end: RationalTime(grid.end))
        var options = ExportOptions(conformJoins: true)
        options.requireCleanCuts = true
        options.copyOnly = true
        let clean = try await CutExporter.copyObstacle(plan: EditPlan(segments: [segment, segment]), options: options)
        XCTAssertNil(clean)
        let inner = try XCTUnwrap(grid.times.dropFirst().first(where: { !grid.cleanSyncTimes.contains($0) }))
        segment.start = RationalTime(inner)
        let plan = EditPlan(segments: [segment])
        let reason = try await CutExporter.copyObstacle(plan: plan, options: options, grids: [source: grid])
        XCTAssertNotNil(reason)
        let out = temp("mov")
        defer { try? FileManager.default.removeItem(at: out) }
        do {
            try await CutExporter.export(plan: plan, destination: out, options: options) { _ in }
            XCTFail("A non-sync start must be refused")
        } catch {
            XCTAssertEqual(error.localizedDescription, reason)
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        }
        segment.start = r(0)
        segment.volume = 0.5
        let sound = try await CutExporter.copyObstacle(plan: EditPlan(segments: [segment]), options: options)
        XCTAssertNotNil(sound)
        let other = try fixture("A1.mov")
        let end = try await FrameGrid.load(other).end
        let mixed = EditPlan(segments: [segment, CutSegment(source: SourceRef(url: other), start: r(0), end: RationalTime(end))])
        let mismatch = try await CutExporter.copyObstacle(plan: mixed, options: options)
        XCTAssertNotNil(mismatch)
        XCTAssertNotEqual(mismatch, sound)
    }

    func testPhotoBetweenVideosSurvivesReopenExportAndFinalier() async throws {
        let root = temp("mixed")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Sources/Resources/Samples")
        let photo = root.appendingPathComponent("photo.mov")
        let context = try XCTUnwrap(CGContext(data: nil, width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
        try await StillMovie.write(XCTUnwrap(context.makeImage()), seconds: 3, fps: 30, to: photo)
        let files = [samples.appendingPathComponent("sample-1.mp4"), photo, samples.appendingPathComponent("sample-2.mp4")]
        var project = EditProject(name: "Travel")
        let builder = try FinalierExport.Builder(parent: root, name: project.name)
        var sources = [FinalierExport.Source]()
        var refs = [UUID: ClipRef]()
        var urls = [UUID: URL]()
        for (i, file) in files.enumerated() {
            let grid = try await FrameGrid.load(file)
            if i == 1 {
                XCTAssertEqual(grid.times.count, 90)
                XCTAssertEqual(grid.end.seconds, 3, accuracy: 0.0001)
                XCTAssertNil(grid.audioRange)
            }
            let name = file.lastPathComponent
            let clip = ClipRef(assetIdentifier: i == 1 ? ClipRef.imagePrefix + name : "bokki-sample:v1:\(i == 0 ? 1 : 2)",
                               filename: name, creationDate: nil, pixelWidth: i == 1 ? 960 : 720, pixelHeight: i == 1 ? 540 : 1280,
                               duration: RationalTime(grid.end))
            try project.insertClip(clip, atTimeline: project.timelineDuration, snap: { _, time in time })
            refs[clip.id] = clip
            urls[clip.id] = file
            let target = try builder.mediaURL(clipID: clip.id, fileName: name)
            try FileManager.default.copyItem(at: file, to: target)
            sources.append(.init(clipID: clip.id, fileName: name, fpsNumerator: i == 1 ? 30 : 24, fpsDenominator: 1,
                                 frameCount: grid.times.count, width: clip.pixelWidth, height: clip.pixelHeight))
        }
        let stillID = project.cuts[1].id
        let source: (ClipRef) -> SourceRef = { SourceRef(id: $0.assetIdentifier, url: urls[$0.id]) }
        var options = ExportOptions(conformJoins: true)
        options.requireCleanCuts = true
        try project.setDeleted(true, cutID: stillID)
        let videosOnly = try project.editPlan(source: source)
        let copy = try await CutExporter.copyObstacle(plan: videosOnly, options: options)
        XCTAssertNil(copy)
        try project.restoreScene(stillID)
        let split = try project.split(atTimeline: CMTime(value: 96, timescale: 24), snap: { _, t in t })
        try project.setDeleted(true, cutID: split.right)
        _ = try project.addSubtitle(text: "다음 장면", atTimeline: CMTime(value: 205, timescale: 24), length: CMTime(value: 1, timescale: 1))
        let reopened = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        let plan = try reopened.editPlan(source: source)
        XCTAssertEqual(plan.segments.map(\.source.url), files)
        let photoFirst = EditPlan(segments: [plan.segments[1], plan.segments[2]])
        let reference = try await CutExporter.referencePicture(plan: photoFirst)
        XCTAssertEqual(reference?.source.url, files[2])
        let blocked = try await CutExporter.copyObstacle(plan: plan, options: options)
        XCTAssertNotNil(blocked)
        let result = try builder.finish(project: reopened, sources: sources, appBuild: "bokki-test")
        let package = try FinalierImport.read(result.packageURL)
        XCTAssertEqual(package.clips.map(\.isDeleted), [false, true, false, false])
        XCTAssertEqual(package.media.count, 3)
        for media in package.media {
            let packaged = try XCTUnwrap(media.fileURL)
            let original = try XCTUnwrap(urls[media.mediaID])
            XCTAssertTrue(FileManager.default.contentsEqual(atPath: packaged.path, andPath: original.path))
        }
        var imported = FinalierImport.project(from: package, refs: refs)
        XCTAssertEqual(imported.cuts.map(\.clipID), reopened.cuts.map(\.clipID))
        XCTAssertEqual(imported.cuts.map(\.isDeleted), reopened.cuts.map(\.isDeleted))
        let after = try imported.editPlan(source: source)
        XCTAssertEqual(after.segments.map(\.duration), plan.segments.map(\.duration))
        XCTAssertEqual(after.subtitles.first?.text, "다음 장면")
        XCTAssertEqual(try XCTUnwrap(after.subtitles.first?.start.seconds), 7.5, accuracy: 0.001)
        try imported.restoreScene(imported.cuts[1].id)
        XCTAssertEqual(imported.keptDuration.seconds, 3 + 242.0 / 24, accuracy: 0.001)
        let output = root.appendingPathComponent("joined.mov")
        let saved = try await CutExporter.exportVerified(plan: after, destination: output, options: options, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(saved.report.ok, saved.report.details.joined(separator: "\n"))
        let grid = try await FrameGrid.load(output)
        XCTAssertEqual(grid.end.seconds, 7 + 121.0 / 24, accuracy: 0.01)
        XCTAssertEqual(grid.times.count, 96 + 72 + 121)
        XCTAssertNotNil(grid.audioRange)
        let asset = AVURLAsset(url: output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let audio = try XCTUnwrap(audioTracks.first)
        let photoQuiet = try await CutVerifier.hasSilentSamples(asset: asset, track: audio, range: CMTimeRange(start: r(4).cmTime, end: r(7).cmTime))
        let openingQuiet = try await CutVerifier.hasSilentSamples(asset: asset, track: audio, range: CMTimeRange(start: r(1).cmTime, end: r(3).cmTime))
        XCTAssertTrue(photoQuiet)
        XCTAssertFalse(openingQuiet)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for t in [3, 4, 5, 6, 7] {
            let image = try await generator.image(at: CMTime(value: Int64(t), timescale: 1)).image
            let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            pixel.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
            let rgba = try XCTUnwrap(pixel.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertEqual(rgba[0] > 210 && rgba[1] < 40 && rgba[2] < 40, (4..<7).contains(t), "Photo at \(t)s")
        }
    }
}
