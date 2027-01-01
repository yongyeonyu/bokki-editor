import AVFoundation
import CoreImage
import XCTest
@testable import BOKKICore

/// Colour looks: reading the table, grading pictures, the made clip, and an export where only the graded cut is re-encoded.
final class LookTests: XCTestCase {
    private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    private func fixture(_ name: String) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-look/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    /// A table that swaps red and blue: unmistakable in any picture.
    private func swapLook(size: Int = 9) -> Look {
        var floats = [Float]()
        let last = Float(size - 1)
        for b in 0..<size { for g in 0..<size { for r in 0..<size { floats += [Float(b) / last, Float(g) / last, Float(r) / last, 1] } } }
        return Look(id: "swap", title: "Swap", size: size, rgba: floats.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    /// The average colour of the frame at `time`, 0…1.
    private func average(of url: URL, at time: CMTime) async throws -> (r: Double, g: Double, b: Double) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: time).image
        let ci = CIImage(cgImage: image)
        let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)])!
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(filter.outputImage!, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    override func setUp() {
        super.setUp()
        DissolveFrame.duration = CMTime(value: 1, timescale: 30)
        LookBaker.clearCache()
    }

    func testCubebinRoundTripAndBadFilesAreRefused() throws {
        let look = swapLook()
        let back = try Look(cubebin: look.cubebin(), id: "swap")
        XCTAssertEqual(back.size, 9)
        XCTAssertEqual(back.title, "Swap")
        XCTAssertEqual(back.rgba, look.rgba)
        XCTAssertThrowsError(try Look(cubebin: Data("nope".utf8) + Data(count: 40), id: "x"))
        XCTAssertThrowsError(try Look(cubebin: look.cubebin().dropLast(4), id: "x"), "a file cut short is refused")
    }

    func testTheShippedLooksRead() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("App/Sources/Resources/Looks")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "cubebin" }
        guard !files.isEmpty else { throw XCTSkip("no looks in \(folder.path)") }
        for file in files {
            let look = try Look(contentsOf: file)
            XCTAssertEqual(look.rgba.count, look.size * look.size * look.size * 16, file.lastPathComponent)
        }
    }

    func testGradingAStill() throws {
        // a plain orange picture: mostly red, little blue
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.5, blue: 0.1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let orange = context.makeImage()!
        func pixel(_ image: CGImage) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: 4)
            let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return p
        }
        let custom = try XCTUnwrap(LookGrader(look: .identity(), intensity: 1, adjustments: ["knot45": 0.35, "tone2": 0.3]).graded(orange))
        XCTAssertGreaterThan(pixel(custom)[1], 130)
        let converted = try XCTUnwrap(LookGrader(look: .identity(), intensity: 0, inputTable: swapLook()).graded(orange))
        XCTAssertGreaterThan(pixel(converted)[2], 210)
        let same = try XCTUnwrap(LookGrader(look: .identity(), intensity: 1).graded(orange))
        XCTAssertEqual(Double(pixel(same)[0]), 0.9 * 255, accuracy: 3, "the identity table changes nothing")
        XCTAssertEqual(Double(pixel(same)[2]), 0.1 * 255, accuracy: 3)
        let swapped = try XCTUnwrap(LookGrader(look: swapLook(), intensity: 1).graded(orange))
        XCTAssertEqual(Double(pixel(swapped)[0]), 0.1 * 255, accuracy: 4, "red and blue change places")
        XCTAssertEqual(Double(pixel(swapped)[2]), 0.9 * 255, accuracy: 4)
        let half = try XCTUnwrap(LookGrader(look: swapLook(), intensity: 0.5).graded(orange))
        // the two are mixed as light (Core Image's linear working space), not as sRGB numbers: half of 0.9 and 0.1 is 0.665
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        let middle = encoded((linear(0.9) + linear(0.1)) / 2) * 255
        XCTAssertEqual(Double(pixel(half)[0]), middle, accuracy: 6, "half strength is between the two")
        XCTAssertEqual(Double(pixel(half)[2]), middle, accuracy: 6)
        XCTAssertEqual(Double(pixel(half)[1]), 0.5 * 255, accuracy: 6, "green is the same in both")
    }

    func testTheMadeClipIsTheRangeWithTheLookAndItsSound() async throws {
        let a = try fixture("A1.mov")
        let source = SourceRef(url: a)
        let range = CMTimeRange(start: t(1), end: t(3))
        let look = CutLook(id: "swap", intensity: 1)
        let made = try await LookBaker.bake(asset: AVURLAsset(url: a), source: source, range: range, look: look, table: swapLook())
        let asset = AVURLAsset(url: made)
        let length = try await asset.load(.duration).seconds
        XCTAssertEqual(length, 2, accuracy: 0.05)
        let sourceHasSound = try await !AVURLAsset(url: a).loadTracks(withMediaType: .audio).isEmpty
        let madeHasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        XCTAssertEqual(madeHasSound, sourceHasSound, "the sound comes along")
        // every picture of the range is in the made clip (the simulator's results had about half; see ENGINE.md)
        let madeFrames = try await FrameGrid.load(made).count
        let sourceFrames = try await FrameGrid.load(a).times.filter { CMTimeCompare($0, range.start) >= 0 && CMTimeCompare($0, range.end) < 0 }.count
        XCTAssertEqual(madeFrames, sourceFrames, "no picture is dropped")
        let before = try await average(of: a, at: t(2)), after = try await average(of: made, at: t(1))
        XCTAssertEqual(after.r, before.b, accuracy: 0.06, "the made clip shows the look")
        XCTAssertEqual(after.b, before.r, accuracy: 0.06)
        XCTAssertEqual(after.g, before.g, accuracy: 0.06)
        let again = try await LookBaker.bake(asset: AVURLAsset(url: a), source: source, range: range, look: look, table: swapLook())
        XCTAssertEqual(again, made, "the same cut and look reuse the made clip")
        XCTAssertNotEqual(LookBaker.cacheURL(source: source, range: range, look: CutLook(id: "swap", intensity: 0.5)), made, "another strength is another clip")
    }

    /// Splitting or shortening a cut after its filter went on must not make the clip again: the piece plays from the
    /// clip made for the longer cut.
    func testAPieceOfAMadeCutIsFoundInsideItsClip() async throws {
        let a = try fixture("A1.mov")
        let source = SourceRef(url: a)
        let look = CutLook(id: "swap", intensity: 1)
        let whole = CMTimeRange(start: t(1), end: t(4))
        XCTAssertNil(LookBaker.find(source: source, range: whole, look: look), "nothing is made yet")
        let made = try await LookBaker.bake(asset: AVURLAsset(url: a), source: source, range: whole, look: look, table: swapLook())
        XCTAssertEqual(LookBaker.find(source: source, range: whole, look: look), MadeLook(url: made, offset: .zero))

        let piece = CMTimeRange(start: t(2), end: t(3))
        let found = try XCTUnwrap(LookBaker.find(source: source, range: piece, look: look))
        XCTAssertEqual(found.url, made)
        XCTAssertEqual(found.offset.seconds, 1, accuracy: 0.0001)
        XCTAssertNil(LookBaker.find(source: source, range: CMTimeRange(start: t(0.5), end: t(3)), look: look), "a longer cut is not inside the clip")
        XCTAssertNil(LookBaker.find(source: source, range: piece, look: CutLook(id: "swap", intensity: 0.5)), "another strength is another clip")
        XCTAssertNil(LookBaker.find(source: source, range: piece, look: CutLook(id: "other", intensity: 1)))

        // the export of the piece plays from the made clip, makes nothing new, and shows the look
        var plan = EditPlan(segments: [CutSegment(source: a, start: RationalTime(piece.start), end: RationalTime(piece.end))])
        plan.segments[0].look = look
        let files = try FileManager.default.contentsOfDirectory(atPath: LookBaker.cacheDirectory.path).filter { $0.hasSuffix(".mov") }
        let swapped = try await LookBaker.substitute(plan)
        XCTAssertEqual(swapped.segments[0].source.url, made)
        XCTAssertEqual(swapped.segments[0].start.seconds, 1, accuracy: 0.0001)
        XCTAssertEqual(swapped.segments[0].end.seconds, 2, accuracy: 0.0001)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: LookBaker.cacheDirectory.path).filter { $0.hasSuffix(".mov") }, files, "no new clip")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("look-piece-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: swapped, destination: out, container: .mov, options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))
        let length = try await AVURLAsset(url: out).load(.duration).seconds
        XCTAssertEqual(length, 1, accuracy: 0.05)
        let before = try await average(of: a, at: t(2.5)), after = try await average(of: out, at: t(0.5))
        XCTAssertEqual(after.r, before.b, accuracy: 0.06, "the piece shows the look, at the right place in the footage")
        XCTAssertEqual(after.b, before.r, accuracy: 0.06)

        // a new launch reads what the clips hold from the files beside them
        LookBaker.forgetIndexForTesting()
        XCTAssertEqual(LookBaker.find(source: source, range: piece, look: look)?.url, made)
    }

    /// `A1.mov` with its pictures on a 12288-tick clock at uneven steps, like the phone footage that failed.
    private func unevenClip() async throws -> URL {
        let to = URL(fileURLWithPath: "/tmp/bokki-look/uneven-12288.mov")
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let asset = AVURLAsset(url: try fixture("A1.mov"))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        // 1. the pictures alone, retimed (one input: the writer never holds it back)
        let pictures = to.deletingLastPathComponent().appendingPathComponent("uneven-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: pictures) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        let writer = try AVAssetWriter(outputURL: pictures, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: try await track.load(.formatDescriptions).first)
        input.mediaTimeScale = 12288
        writer.add(input)
        XCTAssertTrue(reader.startReading()); XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0, CMSampleBufferGetPresentationTimeStamp(sample).isNumeric else { continue }
            var waited = 0
            while !input.isReadyForMoreMediaData, waited < 2000 { try await Task.sleep(nanoseconds: 2_000_000); waited += 1 }
            // steps of 409 and 410 ticks of 1/12288 s (about 30 a second), in display order
            let order = Int64((CMSampleBufferGetPresentationTimeStamp(sample).seconds * 30).rounded())
            var timing = CMSampleTimingInfo(duration: CMTime(value: 409 + (order % 2), timescale: 12288),
                                            presentationTimeStamp: CMTime(value: order * 409 + order / 2, timescale: 12288), decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            XCTAssertTrue(input.append(try XCTUnwrap(copy)), "\(String(describing: writer.error))")
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        // 2. those pictures with the footage's sound beside them, copied
        let made = AVURLAsset(url: pictures)
        let composition = AVMutableComposition()
        let length = try await made.load(.duration)
        for (from, type) in [(made as AVAsset, AVMediaType.video), (asset as AVAsset, .audio)] {
            guard let source = try await from.loadTracks(withMediaType: type).first,
                  let target = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try target.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: .zero)
        }
        let export = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        let temp = to.deletingLastPathComponent().appendingPathComponent("uneven-\(UUID().uuidString).mov")
        try await export.export(to: temp, as: .mov)
        try FileManager.default.moveItem(at: temp, to: to)
        return to
    }

    /// The export refused a cut with a look as "not on a frame boundary": the made clip ended a few microseconds after
    /// the cut's end, because its length is counted in the movie's timescale and the cut's in the footage's.
    func testALookOnFootageWithAnOddClockExports() async throws {
        let clip = try await unevenClip()
        let grid = try await FrameGrid.load(clip)
        // an end that is a frame of the footage but no tick of a 600, 44100 or 48000 clock
        let end = try XCTUnwrap(grid.times.first { $0.seconds > 2 && ($0.value * 48000) % 12288 != 0 && ($0.value * 44100) % 12288 != 0 })
        let start = try XCTUnwrap(grid.syncTimes.first { $0.seconds >= 0 })
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("looks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try swapLook().cubebin().write(to: folder.appendingPathComponent("swap.cubebin"))
        LookLibrary.folder = folder
        defer { try? FileManager.default.removeItem(at: folder) }

        var plan = EditPlan(segments: [CutSegment(source: clip, start: RationalTime(start), end: RationalTime(end))])
        plan.segments[0].look = CutLook(id: "swap", intensity: 1)
        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("look-odd-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))
        let length = try await AVURLAsset(url: out).load(.duration).seconds
        XCTAssertEqual(length, end.seconds - start.seconds, accuracy: 0.05)
    }

    /// The app's own sample clip (24 fps, B-frames, 1/12288 s): the simulator's results of such footage had half the pictures.
    func testTheSampleClipKeepsEveryPictureWhenBaked() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sample = root.appendingPathComponent("App/Sources/Resources/Samples/sample-1.mp4")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("no sample clip") }
        let grid = try await FrameGrid.load(sample)
        let range = CMTimeRange(start: .zero, end: grid.end)
        let made = try await LookBaker.bake(asset: AVURLAsset(url: sample), source: SourceRef(url: sample), range: range,
                                            look: CutLook(id: "swap", intensity: 1), table: swapLook())
        let madeFrames = try await FrameGrid.load(made).count
        XCTAssertEqual(madeFrames, grid.count, "no picture is dropped")
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent("plain-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: plain) }
        let segment = CutSegment(source: SourceRef(url: sample), start: RationalTime(.zero), end: RationalTime(grid.end))
        _ = try await Renderer.renderSegment(asset: AVURLAsset(url: sample), segment: segment, to: plain, bitrateScale: 1)
        let plainFrames = try await FrameGrid.load(plain).count
        XCTAssertEqual(plainFrames, grid.count, "a plain re-encode keeps every picture too")
    }

    func testThePlanCarriesTheLookAndCutsWithDifferentLooksDoNotMerge() throws {
        var p = EditProject(name: "t")
        let clip = ClipRef(assetIdentifier: "A", filename: "a.MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080, duration: RationalTime(value: 6000, timescale: 600))
        p.addClip(clip)
        try p.split(atTimeline: t(4), snap: { _, x in x })
        p.cuts[1].look = CutLook(id: "hanoi_90s", intensity: 0.8)
        let plan = try p.editPlan(source: { _ in SourceRef(url: URL(fileURLWithPath: "/tmp/a.MOV")) })
        XCTAssertEqual(plan.segments.count, 2, "a cut with a look is not merged into its neighbour")
        XCTAssertNil(plan.segments[0].look)
        XCTAssertEqual(plan.segments[1].look, CutLook(id: "hanoi_90s", intensity: 0.8))
        XCTAssertFalse(plan.segments[0].needsRender, "the cut without a look stays a copy")
        XCTAssertTrue(plan.segments[1].needsRender)
    }

    func testExportWithALookOnOneCutVerifiesAndOnlyThatCutChangesColour() async throws {
        let a = try fixture("A1.mov"), b = try fixture("A2.mov")
        var plan = EditPlan(segments: [CutSegment(source: a, start: RationalTime(.zero), end: RationalTime(t(3))),
                                       CutSegment(source: b, start: RationalTime(.zero), end: RationalTime(t(3)))])
        plan.segments[1].look = CutLook(id: "swap", intensity: 1)
        // the baker finds the table in the library: put the test's look where the library reads
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("looks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try swapLook().cubebin().write(to: folder.appendingPathComponent("swap.cubebin"))
        LookLibrary.folder = folder
        defer { try? FileManager.default.removeItem(at: folder) }

        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        XCTAssertNil(prepared.plan.segments[1].look, "the look has become a made clip")
        XCTAssertEqual(prepared.plan.segments[0].source.url, a, "the other cut still plays the footage")
        XCTAssertEqual(prepared.plan.totalDuration.seconds, 6, accuracy: 0.05)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("look-export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let options = ExportOptions(privacyCut: true, conformJoins: true, joinFade: 0.008)
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: options, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))

        let first = try await average(of: a, at: t(1)), firstOut = try await average(of: out, at: t(1))
        XCTAssertEqual(firstOut.r, first.r, accuracy: 0.04, "the cut without a look keeps its colour")
        XCTAssertEqual(firstOut.b, first.b, accuracy: 0.04)
        let second = try await average(of: b, at: t(1)), secondOut = try await average(of: out, at: t(4))
        XCTAssertEqual(secondOut.r, second.b, accuracy: 0.06, "the cut with the look is graded")
        XCTAssertEqual(secondOut.b, second.r, accuracy: 0.06)
    }
}
