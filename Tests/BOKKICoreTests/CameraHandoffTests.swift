import AVFoundation
import XCTest
@testable import BOKKICore

/// Synthetic MOVs from tools/make-camera-fixtures.sh, without photos, GPS or accounts.
final class CameraHandoffTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/clips")
    private let recipe = #"{"lutRecipeVersion":"1","lutScope":"full_frame","lutIdentifier":"shotguide-golden_years_film","lutIntensity":"0.8","lutApplied":"0","outputRole":"original"}"#
    private let lens = #"{"version":1,"matrix":[1,0,0,0,1,0,0,0,1],"appliedToPixels":false}"#

    private func tag(_ key: String, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + key)
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = value as NSString
        return item
    }

    private func info(_ url: URL) async throws -> BokkiCapture {
        let metadata = try await AVURLAsset(url: url).load(.metadata)
        return await BokkiCapture.read(metadata)
    }

    func testConflictingCaptureRolesAndMarkersCannotOfferALook() async {
        let original = tag(BokkiCapture.capture, recipe)
        for items in [
            [tag(BokkiCapture.capture, recipe.replacingOccurrences(of: "original", with: "processed"))],
            [tag(BokkiCapture.capture, recipe.replacingOccurrences(of: "original", with: "pip"))],
            [tag(BokkiCapture.capture, recipe.replacingOccurrences(of: #""lutApplied":"0""#, with: #""lutApplied":"1""#))],
            [tag(BokkiCapture.capture, String(recipe.dropLast()) + #","lutApplied":"1"}"#)],
            [original, original], [original, tag(BokkiCapture.processed, "1")],
            [original, tag(BokkiCapture.processed, "invalid")]
        ] {
            let result = await BokkiCapture.read(items)
            XCTAssertNil(result.recipe)
            XCTAssertNil(result.lookApplied)
        }
        let result = await BokkiCapture.read([original, tag(BokkiCapture.reference, lens.replacingOccurrences(of: "false", with: "true"))])
        XCTAssertEqual(result.calibrationApplied, true)
        XCTAssertEqual(result.recipe?.id, "golden_years_film", "lens correction is independent of the creative look")
    }

    func testPreparedLookKeepsOnlyValidCameraHistory() async throws {
        let fixture = root.appendingPathComponent("camera-2997.mov")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let prior = LookLibrary.folder
        LookLibrary.folder = root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Sources/Resources/Looks")
        defer { LookLibrary.folder = prior; try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("original.mov")
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: fixture), presetName: AVAssetExportPresetPassthrough))
        session.metadata = [tag(BokkiCapture.capture, recipe), tag(BokkiCapture.reference, lens),
                            tag("com.apple.quicktime.title", "unrelated field")]
        try await session.export(to: original, as: .mov)
        let initial = try await info(original)
        let look = try XCTUnwrap(initial.recipe)
        let grid = try await FrameGrid.load(original)
        var shot = CutSegment(source: SourceRef(url: original), start: RationalTime(.zero), end: RationalTime(grid.end))
        shot.look = look
        let made = LookBaker.cacheURL(source: shot.source, range: shot.range, look: look)
        defer { try? FileManager.default.removeItem(at: made) }
        let prepared = try await DissolvePlan.prepare(EditPlan(segments: [shot]))
        defer { prepared.cleanup() }
        XCTAssertNotEqual(prepared.plan.sources.first, shot.source)
        XCTAssertEqual(prepared.plan.cameraSource, shot.source)
        let copyReason = try await CutExporter.copyObstacle(plan: prepared.plan, options: ExportOptions())
        XCTAssertNotNil(copyReason, "preparing the look must not make the edit appear lossless")
        let exported = folder.appendingPathComponent("graded.mov")
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: exported,
                options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, "\(report.failures)")
        let result = try await info(exported)
        XCTAssertTrue(result.fromCamera)
        XCTAssertEqual(result.lookName, initial.lookName)
        XCTAssertNil(result.recipe)
        XCTAssertNil(result.calibrationApplied)
        let metadata = try await AVURLAsset(url: exported).load(.metadata)
        XCTAssertFalse(metadata.contains { $0.identifier == .quickTimeMetadataTitle })
        let applied = tag(BokkiCapture.reference, lens.replacingOccurrences(of: "false", with: "true"))
        let qr = tag(BokkiCapture.processed, "1")
        let protected = await BokkiCapture.movieMetadata([applied, qr], plan: prepared.plan)
        let flags = await BokkiCapture.read(protected)
        XCTAssertEqual(flags.calibrationApplied, true)
        XCTAssertTrue(flags.qrProcessed)
        var stale = prepared.plan
        stale.segments.append(shot)
        XCTAssertNil(stale.cameraSource)
        let copy = try JSONDecoder().decode(EditPlan.self, from: JSONEncoder().encode(prepared.plan))
        XCTAssertNotEqual(copy.cameraSource, shot.source, "the original reference must never be serialized into a prepared plan")
    }

    func testMovieVerificationRejectsStaleReferencesAndMissingQR() async throws {
        let url = root.appendingPathComponent("camera-2997.mov")
        let asset = AVURLAsset(url: url)
        for expected in [[tag(BokkiCapture.processed, "1")], [tag(BokkiCapture.reference, lens)]] {
            do {
                try await BokkiCapture.verifyMovieMetadata(expected, in: asset)
                XCTFail("Missing camera information must not pass")
            } catch is CoreError {}
        }
        let time = try await FrameGrid.load(url).end
        let clip = CutSegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(time))
        let source = [tag(BokkiCapture.capture, recipe), tag(BokkiCapture.reference, lens)]
        let result = await BokkiCapture.movieMetadata(source, plan: EditPlan(segments: [clip]), pictureRendered: true)
        let rendered = await BokkiCapture.read(result)
        XCTAssertEqual(rendered.calibrationApplied, false, "a plain boundary encode did not grade the video")
        XCTAssertNil(rendered.recipe)
        let text = try await result.first?.load(.stringValue)
        XCTAssertFalse(try XCTUnwrap(text).contains("original"))
    }

    func testFilterMarkersSurviveBurnedCaptionsAndAudioMix() async throws {
        let fixture = root.appendingPathComponent("camera-2997.mov")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("filter.mov")
        let base = folder.appendingPathComponent("captioned.mov")
        let mixed = folder.appendingPathComponent("mixed.mov")
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: fixture), presetName: AVAssetExportPresetPassthrough))
        let applied = tag(BokkiCapture.reference, lens.replacingOccurrences(of: "false", with: "true"))
        let qr = tag(BokkiCapture.processed, "1")
        session.metadata = [applied, qr]
        try await session.export(to: source, as: .mov)
        let original = try await info(source)
        XCTAssertTrue(original.qrProcessed && original.calibrationApplied == true)
        let grid = try await FrameGrid.load(source)
        let shot = CutSegment(source: SourceRef(url: source), start: RationalTime(.zero), end: RationalTime(grid.end))
        let cue = SubtitleCue(start: RationalTime(.zero), end: shot.end, text: "BOKKI")
        let plan = EditPlan(segments: [shot], subtitles: [cue])
        let prepared = try await DissolvePlan.prepare(plan, burnSubtitles: true)
        defer { prepared.cleanup() }
        XCTAssertTrue(prepared.plan.segments.contains { $0.prerendered })
        XCTAssertEqual(prepared.plan.cameraSource, shot.source)
        let (_, verified, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: base,
            options: ExportOptions(conformJoins: true), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(verified.ok, "\(verified.failures)")
        let audio = AudioSegment(source: SourceRef(url: fixture), start: RationalTime(.zero),
                                 end: RationalTime(value: 1, timescale: 1), outputStart: RationalTime(.zero), volume: 0.3)
        let mix = try await AudioMix.apply(exported: base, audio: [audio], to: mixed)
        XCTAssertTrue(mix.mixed)
        let report = try await AudioMix.verify(original: base, mixed: mixed, audio: [audio])
        XCTAssertTrue(report.ok, "\(report.failures)")
        let result = try await info(mixed)
        XCTAssertEqual(result, original)
        let wrongLens = tag(BokkiCapture.reference, lens.replacingOccurrences(of: "false", with: "true")
            .replacingOccurrences(of: "[1,0,0", with: "[0.9,0,0"))
        do {
            try await BokkiCapture.verifyMovieMetadata([wrongLens, qr], in: AVURLAsset(url: mixed))
            XCTFail("the same applied flag with a different matrix is not a match")
        } catch is CoreError {}
    }

    func testMixedSDRAndHLGCannotSilentlyUseCopyOnly() async throws {
        var clips: [CutSegment] = []
        for name in ["camera-2997.mov", "camera-hlg-5994.mov"] {
            let url = root.appendingPathComponent(name)
            let grid = try await FrameGrid.load(url)
            clips.append(CutSegment(source: SourceRef(url: url), start: RationalTime(.zero), end: RationalTime(grid.end)))
        }
        let plan = EditPlan(segments: clips)
        var settings = ExportOptions(conformJoins: true)
        settings.requireCleanCuts = true
        settings.copyOnly = true
        let obstacle = try await CutExporter.copyObstacle(plan: plan, options: settings)
        XCTAssertNotNil(obstacle)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try await CutExporter.export(plan: plan, destination: url, options: settings) { _ in }
            XCTFail("copy-only must reject a mixed HDR and SDR edit")
        } catch is CoreError { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)) }

        // The normal setting conforms to the reference (higher rate at the same resolution).
        settings.copyOnly = false
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: url,
            options: settings, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: " | "))
        let result = try await FormatSignature.read(url)
        XCTAssertTrue(result.transfer.contains("HLG"))
        XCTAssertTrue(result.matrix.contains("2020"))
        XCTAssertTrue(result.primaries.contains("2020"))
        XCTAssertEqual(result.frameRate, 60000.0 / 1001, accuracy: 0.01)
        let grid = try await FrameGrid.load(url)
        XCTAssertEqual(grid.times.count, 240)
        let worst = grid.times.enumerated().map { abs($0.element.seconds - Double($0.offset) * 1001 / 60000) }.max()
        XCTAssertLessThan(try XCTUnwrap(worst), 0.001)
        XCTAssertEqual(grid.end.seconds, 4.004, accuracy: 0.001)
        let audioTracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        let audio = try XCTUnwrap(audioTracks.first)
        let audioRange = try await audio.load(.timeRange)
        XCTAssertEqual(audioRange.end.seconds, grid.end.seconds, accuracy: 0.001)
    }

    func testFractionalSDR() async throws { try await roundTrip(rate: 30000) }
    func testFractionalHLG() async throws { try await roundTrip(rate: 60000) }

    func testCamera709With601MatrixIsNotRelabelled() async throws {
        let input = root.appendingPathComponent("camera-601-2997.mov")
        let source = try await FormatSignature.read(input)
        XCTAssertTrue(source.colorDescription.contains("601"))
        var different = source
        different.matrix = "ITU_R_709_2"
        XCTAssertEqual(source.issues(comparedWith: different), [.colorSpace(source.matrix, different.matrix)])
        XCTAssertFalse(source.matchesCopiedPicture(different))
        try await roundTrip(rate: 30000, matrix601: true)
    }

    private func roundTrip(rate: Int32, matrix601: Bool = false) async throws {
        let hdr = rate == 60000
        let fixture = root.appendingPathComponent(matrix601 ? "camera-601-2997.mov" : (hdr ? "camera-hlg-5994.mov" : "camera-2997.mov"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("camera.mov")
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: fixture), presetName: AVAssetExportPresetPassthrough))
        let rendered = recipe.replacingOccurrences(of: "original", with: "processed")
            .replacingOccurrences(of: #""lutApplied":"0""#, with: #""lutApplied":"1""#)
        var items = [tag("com.apple.quicktime.software", "BOKKI CAM TEST"),
                     tag(BokkiCapture.capture, hdr ? rendered : recipe),
                     tag(BokkiCapture.reference, hdr ? lens.replacingOccurrences(of: "false", with: "true") : lens)]
        if hdr { items.append(tag(BokkiCapture.processed, "1")) }
        session.metadata = items
        try await session.export(to: source, as: .mov)
        let original = try await info(source)
        XCTAssertEqual(original.lookApplied, hdr)
        XCTAssertEqual(original.calibrationApplied, hdr)
        XCTAssertEqual(original.qrProcessed, hdr)
        let signature = try await FormatSignature.read(source)
        XCTAssertTrue(signature.primaries.contains(hdr ? "2020" : "709"))
        XCTAssertTrue(signature.transfer.contains(hdr ? "HLG" : "709"))
        XCTAssertTrue(signature.matrix.contains(matrix601 ? "601" : (hdr ? "2020" : "709")))
        XCTAssertNotEqual(signature.transform, [1,0,0,1])
        XCTAssertEqual(signature.audio.first?.sampleRate, 48000)
        let step = CMTime(value: 1001, timescale: rate)
        let half = Int(rate / 1000)
        let grid = try await FrameGrid.load(source)
        XCTAssertEqual(grid.times.count, half * 2)
        let middle = CMTimeMultiply(step, multiplier: Int32(half))
        XCTAssertTrue(grid.cleanSyncTimes.contains(middle))
        let head = CutSegment(source: SourceRef(url: source), start: RationalTime(.zero), end: RationalTime(middle))
        let tail = CutSegment(source: head.source, start: RationalTime(middle), end: RationalTime(grid.end))
        var second = head
        second.source = SourceRef(url: fixture)
        var options = ExportOptions()
        options.requireCleanCuts = true
        options.copyOnly = true
        for (name, parts) in [("tail", [tail]), ("reordered", [tail,head]), ("merged", [tail,second])] {
            let output = folder.appendingPathComponent(name + ".mov")
            let plan = EditPlan(segments: parts)
            let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: output, options: options, progress: { _ in }, verifyProgress: { _ in })
            XCTAssertTrue(report.ok, "\(name) \(report.failures)")
            let written = try await info(output)
            if name == "merged" { XCTAssertFalse(written.recognized) } else { XCTAssertEqual(written, original) }
            let result = try await FormatSignature.read(output)
            XCTAssertEqual(result.transform, signature.transform)
            XCTAssertEqual(result.audio, signature.audio)
            XCTAssertEqual(result.fullRange, signature.fullRange)
            XCTAssertEqual(result.primaries, signature.primaries)
            XCTAssertEqual(result.matrix, signature.matrix)
            XCTAssertEqual(result.transfer, signature.transfer)
            let frames = try await FrameGrid.load(output)
            XCTAssertEqual(frames.times.count, half * parts.count)
            let mismatch = frames.times.enumerated().first { $0.element != CMTimeMultiply(step, multiplier: Int32($0.offset)) }
            XCTAssertNil(mismatch, "\(name) frame spacing")
            XCTAssertEqual(frames.end.seconds, middle.seconds * Double(parts.count), accuracy: 1 / Double(rate))
            let audioTracks = try await AVURLAsset(url: output).loadTracks(withMediaType: .audio)
            let audio = try XCTUnwrap(audioTracks.first)
            let range = try await audio.load(.timeRange)
            XCTAssertEqual(range.start.seconds, 0, accuracy: 0.001)
            XCTAssertEqual(range.end.seconds, frames.end.seconds, accuracy: 0.001)
        }
        let intact = folder.appendingPathComponent("intact.mov")
        try await Remuxer.remux(source: source, destination: intact, container: .mov) { _ in }
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: intact))
    }
}
