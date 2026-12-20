import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BOKKICore

final class CameraInteropTests: XCTestCase {
    let still = "BOKKI CAM;OS=example;lutIdentifier=shotguide-golden_years_film;lutRecipeVersion=1;lutScope=full_frame;lutApplied=0;lutIntensity=0.8;outputRole=original"
    let recipe = #"{"lutRecipeVersion":"1","lutScope":"full_frame","lutIdentifier":"shotguide-golden_years_film","lutIntensity":"0.8","lutApplied":"0","outputRole":"original","nativeOriginalPreserved":"1","extra":"time: 12:50"}"#
    let lens = #"{"version":1,"matrix":[1,0,0,0,1,0,0,0,1],"appliedToPixels":true}"#

    private func tag(_ name: String, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + name)
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = value as NSString
        return item
    }

    func testJoinPSNRMatchesSampledGrid() throws {
        func make(_ width: Int) throws -> CVPixelBuffer {
            var value: CVPixelBuffer?
            let status = CVPixelBufferCreate(nil, width, 66, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &value)
            XCTAssertEqual(status, kCVReturnSuccess)
            let buffer = try XCTUnwrap(value)
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)), 42, 66 * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
            return buffer
        }
        let a = try make(130), b = try make(132)
        XCTAssertEqual(QualityVerifier.joinPSNR(a, b, stride: 4), 99)
        CVPixelBufferLockBaseAddress(b, [])
        if let base = CVPixelBufferGetBaseAddressOfPlane(b, 0) {
            base.storeBytes(of: UInt8(199), toByteOffset: 64 * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + 128, as: UInt8.self)
            base.storeBytes(of: UInt8(0), toByteOffset: 3, as: UInt8.self)
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        for step in [1, 3, 4, 8] {
            let ref = QualityVerifier.metrics(QualityVerifier.lumaGrid(a, stride: step), QualityVerifier.lumaGrid(b, stride: step))
            XCTAssertEqual(QualityVerifier.joinPSNR(a, b, stride: step), ref.psnr, accuracy: 1e-10)
        }
    }

    func testExportGridRequiresUnchangedFile() async throws {
        let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips")
        let files = FileManager.default
        let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try files.copyItem(at: clips.appendingPathComponent("camera-bframes-2997.mov"), to: url)
        defer { try? files.removeItem(at: url) }
        let source = SourceRef(url: url)
        let grid = try await FrameGrid.load(url)
        let provider = FileSourceProvider(grids: [source: grid])
        XCTAssertEqual(provider.currentGrid(for: source)?.count, 60)
        XCTAssertFalse(grid.matchesFile(clips.appendingPathComponent("camera-bframes-2997.mov")))
        let untracked = try await FrameGrid.load(AVURLAsset(url: url))
        XCTAssertFalse(untracked.matchesFile(url))

        let original = try Data(contentsOf: url)
        let date = try files.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        try original.write(to: url, options: .atomic)
        if let date { try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        XCTAssertNil(provider.currentGrid(for: source))
        let other = clips.appendingPathComponent("camera-rec709.mov")
        try Data(contentsOf: other).write(to: url, options: .atomic)
        let fresh = try await SourceAssets(provider: provider).frameGrid(for: source)
        let expected = try await FrameGrid.load(other)
        XCTAssertEqual(fresh.times, expected.times)
        XCTAssertNotEqual(fresh.times, grid.times)
        try files.removeItem(at: url)
        XCTAssertFalse(fresh.matchesFile(url))
    }

    func testWholeBFrameMovieRetainsLastDecodeSampleAndTrimStillCuts() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips/camera-bframes-2997.mov")
        let grid = try await FrameGrid.load(source)
        XCTAssertTrue(grid.hasReordering)
        XCTAssertEqual(grid.count, 60)
        XCTAssertEqual(grid.end, CMTime(value: 60_060, timescale: 30_000))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var options = ExportOptions()
        options.requireCleanCuts = true
        options.copyOnly = true
        for n in [60, 30] {
            let end = CMTime(value: Int64(n) * 1001, timescale: 30_000)
            let segment = CutSegment(source: source, start: RationalTime(.zero), end: RationalTime(end))
            let result = root.appendingPathComponent("clip-\(n).mov")
            let export = try await CutExporter.exportVerified(plan: EditPlan(segments: [segment]), destination: result,
                options: options, progress: { _ in }, verifyProgress: { _ in })
            XCTAssertTrue(export.report.ok, "\(export.report.failures)")
            let output = try await FrameGrid.load(result)
            XCTAssertEqual(output.times, Array(grid.times.prefix(n)))
            if n == 60 {
                XCTAssertEqual(output.end, grid.end)
                XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: result))
            }
        }
    }

    func testCancelledTransferDoesNotNeedAnotherWriterCallback() async {
        let ready = expectation(description: "Both tracks registered")
        let stopped = expectation(description: "Cancellation wakes stalled callbacks")
        let transfer = Task {
            await PumpLanes.run(count: 2) { lanes in
                XCTAssertTrue(lanes.enter(0))
                lanes.exit(0)
                ready.fulfill()
                // Neither input becomes ready again.
            }
            stopped.fulfill()
        }
        await fulfillment(of: [ready], timeout: 5)
        transfer.cancel()
        await fulfillment(of: [stopped], timeout: 5)
    }

    func testEarlyWriterFailureWaitsForActiveCallbackAndBlocksLateCallback() {
        let group = DispatchGroup()
        let lanes = PumpLanes(count: 2, group: group)
        XCTAssertTrue(lanes.enter(0))
        lanes.endAll()
        XCTAssertFalse(lanes.enter(1))
        XCTAssertEqual(group.wait(timeout: .now()), .timedOut)
        lanes.exit(0)
        lanes.endAll()
        XCTAssertFalse(lanes.enter(0))
        XCTAssertEqual(group.wait(timeout: .now()), .success)
    }

    func testLegacyLookNamesAndMatchingPolicy() async throws {
        let aliases = [("lisbon_polaroid","porto_film","Porto",false), ("quebec_autumn","kyoto_film","Kyoto",false),
                       ("hong_kong_90s","hanoi_90s","Hanoi",true), ("hong_kong_street","tokyo_street","Tokyo",true)]
        for (old, new, name, available) in aliases {
            let json = recipe.replacingOccurrences(of: "golden_years_film", with: old)
            let capture = await BokkiCapture.read([tag(BokkiCapture.capture, json)])
            let photo = try XCTUnwrap(BokkiCapture.photoLook(comment: still.replacingOccurrences(of: "golden_years_film", with: old)))
            XCTAssertEqual(capture, photo.capture)
            XCTAssertEqual(capture.lookName, name)
            XCTAssertEqual(capture.recipe, CutLook(id: new, intensity: 0.8))
            XCTAssertEqual(CameraLookCatalog.supported.contains(new), available)
        }
        for (id, name) in CameraLookCatalog.cities {
            let json = recipe.replacingOccurrences(of: "golden_years_film", with: id)
            let capture = await BokkiCapture.read([tag(BokkiCapture.capture, json)])
            XCTAssertEqual(capture.lookName, name)
        }
        let unknown = await BokkiCapture.read([tag(BokkiCapture.capture, recipe.replacingOccurrences(of: "golden_years_film", with: "future"))])
        XCTAssertNil(unknown.recipe)
    }

    func testPhotoRecipeOnlyKeepsSafeFieldsAcrossProjectReopen() throws {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(canvas.makeImage())
        for type in [UTType.jpeg, UTType.heic] {
            for applied in [true, false] {
                let data = NSMutableData()
                let writer = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
                let text = applied ? still.replacingOccurrences(of: "original", with: "processed").replacingOccurrences(of: "lutApplied=0", with: "lutApplied=1") : still
                let exif = [kCGImagePropertyExifUserComment: text + ";private=not-for-export"]
                CGImageDestinationAddImage(writer, image, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
                XCTAssertTrue(CGImageDestinationFinalize(writer))
                var clip = ClipRef(assetIdentifier: ClipRef.imagePrefix + "scene.mov", filename: "scene", creationDate: nil,
                                   pixelWidth: 128, pixelHeight: 128, duration: RationalTime(value: 3, timescale: 1))
                clip.photoLook = try XCTUnwrap(BokkiCapture.photoLook(in: data as Data), type.identifier)
                var project = EditProject(name: "CAM")
                project.addClip(clip)
                let json = try project.jsonData()
                XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("not-for-export"))
                let restored = try EditProject.decode(json)
                let read = try XCTUnwrap(restored.clips.first?.photoLook?.capture)
                XCTAssertEqual(read.lookApplied, applied)
                XCTAssertEqual(read.lookName, "Rome")
                XCTAssertEqual(read.lookPercent, 80)
                let targets = restored.lookTargets(captures: [clip.id: read], supported: CameraLookCatalog.supported)
                XCTAssertEqual(targets.count, applied ? 0 : 1)
            }
        }
    }

    func testLowStrengthSurvivesAndDistinctAmountsDoNotReuseARender() async throws {
        let input = recipe.replacingOccurrences(of: "0.8", with: "0.035")
        let capture = await BokkiCapture.read([tag(BokkiCapture.capture, input)])
        let first = try XCTUnwrap(capture.recipe)
        XCTAssertEqual(first.intensity, 0.035)
        let stillLook = try XCTUnwrap(BokkiCapture.photoLook(comment: still.replacingOccurrences(of: "0.8", with: "0.035")))
        XCTAssertEqual(stillLook.capture.recipe, first)
        let other = CutLook(id: first.id, intensity: 0.0354)
        let source = SourceRef(id: "low")
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        XCTAssertNotEqual(LookBaker.cacheURL(source: source, range: range, look: first),
                          LookBaker.cacheURL(source: source, range: range, look: other))
    }

    func testIgnoreDevelopedRawConflictsRegionsAndInvalidPhotoFields() {
        for text in ["bokki-recipe: " + recipe, still + ";lutApplied=1", still + ";key=" + String(repeating: "x", count: 17_000),
                     still.replacingOccurrences(of: "full_frame", with: "regions"),
                     still.replacingOccurrences(of: "original", with: "processed"),
                     still.replacingOccurrences(of: "0.8", with: "NaN"),
                     still.replacingOccurrences(of: "0.8", with: "0"),
                     still.replacingOccurrences(of: "0.8", with: "1.01")] {
            XCTAssertNil(BokkiCapture.photoLook(comment: text))
        }
    }

    func testDuplicateRenderCannotReviveFirstCameraRecord() async {
        let cam = tag(BokkiCapture.capture, recipe), marker = tag(BokkiCapture.processed, "1")
        let correction = tag(BokkiCapture.reference, lens)
        let clip = CutSegment(source: SourceRef(id: "a"), start: RationalTime(.zero), end: RationalTime(value: 1, timescale: 1))
        let rendered = await BokkiCapture.movieMetadata([cam, cam, marker, correction], plan: EditPlan(segments: [clip]), pictureRendered: true)
        XCTAssertEqual(rendered.map(\.identifier), [marker.identifier, correction.identifier])
        let read = await BokkiCapture.read(rendered)
        XCTAssertTrue(read.qrProcessed)
        XCTAssertEqual(read.calibrationApplied, true)
        XCTAssertNil(read.recipe)
    }

    func testIndependentMarkersOnSingleMOVAndMixedLocationRemoval() async throws {
        let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips")
        let fixture = clips.appendingPathComponent("camera-2997.mov")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let location = "com.apple.quicktime.location.ISO6709"
        for filtered in [true, false] {
            let prefix = filtered ? "qr" : "lens"
            let original = root.appendingPathComponent(prefix + ".mov")
            let writer = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: fixture), presetName: AVAssetExportPresetPassthrough))
            writer.metadata = [tag(location, "+00.0000+000.0000/"),
                               filtered ? tag(BokkiCapture.processed, "1") : tag(BokkiCapture.reference, lens)]
            try await writer.export(to: original, as: .mov)
            let grid = try await FrameGrid.load(original)
            let clip = CutSegment(source: original, start: RationalTime(.zero), end: RationalTime(grid.end))
            var other = clip
            other.source = SourceRef(url: fixture)
            var options = ExportOptions()
            options.copyOnly = true
            for kind in ["single", "mixed", "mp4"] {
                let container: OutputContainer = kind == "mp4" ? .mp4 : .mov
                let plan = EditPlan(segments: kind == "mixed" ? [clip, other] : [clip])
                let output = root.appendingPathComponent(prefix + "-" + kind + "." + container.fileExtension)
                let export = try await CutExporter.exportVerified(plan: plan, destination: output, container: container,
                    options: options, progress: { _ in }, verifyProgress: { _ in })
                XCTAssertTrue(export.report.ok, "\(export.report.failures)")
                let items = try await AVURLAsset(url: output).load(.metadata)
                let capture = await BokkiCapture.read(items)
                XCTAssertEqual(capture.qrProcessed, filtered && kind == "single")
                XCTAssertEqual(capture.calibrationApplied, !filtered && kind == "single" ? true : nil)
                XCTAssertEqual(items.contains { $0.identifier?.rawValue == "mdta/" + location }, kind == "single")
                let frames = try await FrameGrid.load(output)
                XCTAssertEqual(frames.times.count, grid.count * plan.segments.count)
                XCTAssertTrue(frames.times.enumerated().allSatisfy { $0.element == CMTime(value: 1001 * Int64($0.offset), timescale: 30000) })
            }
        }
    }

    func testPartialRenderThenEncoderCopyAt2997() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips/camera-2997.mov")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for processed in [false, true] {
            let prefix = processed ? "filter" : "cam"
            let input = root.appendingPathComponent(prefix + ".mov")
            let result = root.appendingPathComponent(prefix + "-cut.mov")
            let output = root.appendingPathComponent(prefix + "-copy.mov")
            let writer = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: fixture), presetName: AVAssetExportPresetPassthrough))
            let settings = processed ? recipe.replacingOccurrences(of: "original", with: "processed")
                .replacingOccurrences(of: #""lutApplied":"0""#, with: #""lutApplied":"1""#) : recipe
            var tags = [tag(BokkiCapture.capture, settings), tag(BokkiCapture.reference, lens)]
            if processed { tags.append(tag(BokkiCapture.processed, "1")) }
            writer.metadata = tags
            try await writer.export(to: input, as: .mov)
            let grid = try await FrameGrid.load(input)
            let part = CutSegment(source: input, start: RationalTime(grid.times[12]), end: RationalTime(grid.end))
            var options = ExportOptions()
            options.requireCleanCuts = true
            let plan = EditPlan(segments: [part])
            let split = try XCTUnwrap(ExportPlanner.resolve(plan: plan, grids: [part.source: grid], options: options).first)
            XCTAssertNotNil(split.head)
            XCTAssertEqual(split.copy?.start, grid.times[30])
            let export = try await CutExporter.exportVerified(plan: plan, destination: result, options: options, progress: { _ in }, verifyProgress: { _ in })
            XCTAssertTrue(export.report.ok, "\(export.report.failures)")
            XCTAssertTrue(export.options.forceRender.isEmpty)
            try await Remuxer.remux(source: result, destination: output, container: .mov) { _ in }
            XCTAssertEqual(try Data(contentsOf: result), try Data(contentsOf: output))
            let items = try await AVURLAsset(url: output).load(.metadata)
            let capture = await BokkiCapture.read(items)
            XCTAssertNil(capture.recipe)
            XCTAssertEqual(capture.lookApplied, processed ? true : nil)
            XCTAssertEqual(capture.qrProcessed, processed)
            XCTAssertEqual(capture.calibrationApplied, true)
            let raw = try await items.first { $0.identifier?.rawValue == "mdta/" + BokkiCapture.capture }?.load(.stringValue)
            let text = try XCTUnwrap(raw)
            XCTAssertFalse(text.contains("nativeOriginalPreserved"))
            XCTAssertFalse(text.contains("original"))
            XCTAssertTrue(text.contains("time: 12:50"))
            let after = try await FrameGrid.load(output)
            XCTAssertEqual(after.times, grid.times.dropFirst(12).map { $0 - grid.times[12] })
            let a = try await FormatSignature.read(input), b = try await FormatSignature.read(output)
            XCTAssertEqual(a.transform, b.transform)
            XCTAssertEqual(a.primaries, b.primaries)
            XCTAssertEqual(a.transfer, b.transfer)
            XCTAssertEqual(a.matrix, b.matrix)
            XCTAssertEqual(a.fullRange, b.fullRange)
        }
    }
}
