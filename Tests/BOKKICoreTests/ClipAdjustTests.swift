import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// Turn, mirror and crop of one clip. The layout is one function for the export and the preview, so the arithmetic is
/// checked here on plain rectangles; the export test then checks that an adjusted clip is re-encoded and still verifies.
final class ClipAdjustTests: XCTestCase {
    private let frame = CGSize(width: 1920, height: 1080)

    /// Where a stored pixel ends up in a frame of the same size as the clip (no camera rotation).
    private func place(_ p: CGPoint, _ adjust: ClipAdjust?, fill: Bool = false) -> CGPoint {
        p.applying(JoinLayout.transform(naturalSize: frame, preferredTransform: .identity, targetNaturalSize: frame, targetTransform: .identity, fill: fill, adjust: adjust))
    }

    private func assertPoint(_ a: CGPoint, _ b: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 0.01, file: file, line: line)
    }

    func testNoAdjustmentIsThePlainLayout() {
        let plain = JoinLayout.transform(naturalSize: frame, preferredTransform: .identity, targetNaturalSize: frame, targetTransform: .identity)
        XCTAssertEqual(JoinLayout.transform(naturalSize: frame, preferredTransform: .identity, targetNaturalSize: frame, targetTransform: .identity, adjust: ClipAdjust()), plain)
        XCTAssertNil(JoinLayout.cropRectangle(naturalSize: frame, preferredTransform: .identity, adjust: ClipAdjust()))
    }

    func testMirrorSwapsLeftAndRight() {
        let flipped = ClipAdjust(isFlipped: true)
        assertPoint(place(CGPoint(x: 0, y: 0), flipped), CGPoint(x: 1920, y: 0))
        assertPoint(place(CGPoint(x: 1920, y: 1080), flipped), CGPoint(x: 0, y: 1080))
    }

    /// A quarter turn clockwise: the picture's top-left goes to the top-right, and the 16:9 picture stands upright
    /// in the 16:9 frame, fitted to its height and centred.
    func testAQuarterTurnClockwiseFitsUprightInTheFrame() {
        let turned = ClipAdjust(quarterTurns: 1)
        let scale = 1080.0 / 1920.0, width = 1080 * scale, left = (1920 - width) / 2
        assertPoint(place(CGPoint(x: 0, y: 0), turned), CGPoint(x: left + width, y: 0))            // top-left -> top-right
        assertPoint(place(CGPoint(x: 1920, y: 0), turned), CGPoint(x: left + width, y: 1080))      // top-right -> bottom-right
        assertPoint(place(CGPoint(x: 0, y: 1080), turned), CGPoint(x: left, y: 0))                 // bottom-left -> top-left
    }

    func testFourQuarterTurnsAreNone() {
        XCTAssertEqual(ClipAdjust(quarterTurns: 4), ClipAdjust())
        XCTAssertEqual(ClipAdjust(quarterTurns: 3).turned(clockwise: true), ClipAdjust())
        XCTAssertEqual(ClipAdjust().turned(clockwise: false).quarterTurns, 3)
    }

    /// Cropping a quarter off each side keeps the middle, and the kept part is what gets fitted to the frame.
    func testCropKeepsTheMiddleAndFillsTheFrameWithIt() {
        let crop = ClipAdjust(cropLeft: 0.25, cropRight: 0.25, cropTop: 0.25, cropBottom: 0.25)
        XCTAssertEqual(JoinLayout.cropRectangle(naturalSize: frame, preferredTransform: .identity, adjust: crop), CGRect(x: 480, y: 270, width: 960, height: 540))
        assertPoint(place(CGPoint(x: 480, y: 270), crop), .zero)
        assertPoint(place(CGPoint(x: 1440, y: 810), crop), CGPoint(x: 1920, y: 1080))
    }

    /// A phone clip is stored sideways with a rotation; the crop is said as the picture is seen, so "top" must come
    /// out as the matching edge of the stored pixels.
    func testCropOfARotatedClipIsInStoredPixels() {
        let stored = CGSize(width: 1920, height: 1080)
        let portrait = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)                   // seen as 1080 x 1920
        let rect = JoinLayout.cropRectangle(naturalSize: stored, preferredTransform: portrait, adjust: ClipAdjust(cropTop: 0.5))
        XCTAssertEqual(rect?.width ?? 0, 960, accuracy: 0.01)                                        // half of the seen height is half of the stored width
        XCTAssertEqual(rect?.height ?? 0, 1080, accuracy: 0.01)
        XCTAssertEqual(rect?.minX ?? 0, 960, accuracy: 0.01)                                         // seen top = stored left, so the kept half starts in the middle
    }

    func testCropNeverTakesEverything() {
        let all = ClipAdjust(cropLeft: 0.8, cropRight: 0.8)
        XCTAssertLessThanOrEqual(all.cropLeft + all.cropRight, ClipAdjust.cropLimit)
    }

    func testAnAdjustedClipReachesTheExportPlan() throws {
        var project = EditProject(name: "t")
        let ref = ClipRef(assetIdentifier: "a", filename: "a.MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                          duration: RationalTime(value: 6000, timescale: 600))
        project.addClip(ref)
        let clip = ref.id
        project.setClipAdjust(clipID: clip, adjust: ClipAdjust(quarterTurns: 1))
        let plan = try project.editPlan(source: { SourceRef(id: $0.assetIdentifier) })
        XCTAssertEqual(plan.segments.first?.source.adjust, ClipAdjust(quarterTurns: 1))
        project.setClipAdjust(clipID: clip, adjust: ClipAdjust())
        XCTAssertNil(project.clipAdjusts, "an adjustment that changes nothing is not stored")
    }

    // MARK: export

    private func fixture(_ name: String) throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("missing clip \(url.path)") }
        return url
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }

    func testTimingOnlyScanPreservesHiddenAndVisibleSamples() async throws {
        try await compareTimingScans(url: fixture("ui-film.mov"), end: 29.5)
        try await compareTimingScans(url: fixture("camera-bframes-2997.mov"), end: 0.9)
        // Optional 3s, 30fps, GOP 30 synthetic UHD movie, with a mid-GOP start.
        if let path = ProcessInfo.processInfo.environment["BOKKI_UHD_SCAN_FIXTURE"] {
            try await compareTimingScans(url: URL(fileURLWithPath: path), end: 2.5)
        }
    }

    private func compareTimingScans(url: URL, end: Double) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let map = MediaEditIndex(segments: try await track.load(.segments))
        let range = CMTimeRange(start: r(0.5).cmTime, end: r(end).cmTime)
        var full = [Double](), timing = [Double]()
        for pass in 0..<6 {
            var reference: CutVerifier.VideoRead?
            var fast: CutVerifier.VideoTiming?
            for hashed in pass.isMultiple(of: 2) ? [true, false] : [false, true] {
                let start = ProcessInfo.processInfo.systemUptime
                if hashed {
                    reference = try await CutVerifier.videoFrames(asset: asset, track: track, range: range, origin: range.start, mapping: map)
                    full.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                } else {
                    fast = try await CutVerifier.videoTiming(asset: asset, track: track, range: range, origin: range.start, mapping: map)
                    timing.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                }
            }
            let a = try XCTUnwrap(reference), b = try XCTUnwrap(fast)
            XCTAssertFalse(a.shown.isEmpty)
            XCTAssertEqual(a.shown.map(\.time), b.shown)
            XCTAssertGreaterThan(b.hiddenCount, 0)
            XCTAssertEqual(a.hiddenHashes.count, b.hiddenCount)
            if pass == 0 { print("TimingVerifier visible=\(b.shown.count) hidden=\(b.hiddenCount)") }
        }
        print("TimingVerifier ms full=\(full) timing=\(timing)")
    }

    func testHighRateCutAndReframePreserveAllPresentationTimes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for fps: Int32 in [120, 240] {
            let width = fps == 120 ? 160 : 96
            let height = fps == 120 ? 96 : 160
            let canvas = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            canvas.setFillColor(gray: 0.8, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let input = dir.appendingPathComponent("input\(fps).mov")
            try await StillMovie.write(XCTUnwrap(canvas.makeImage()), seconds: 1, fps: fps, preserveAlpha: false, to: input)
            var source = SourceRef(url: input)
            source.adjust = ClipAdjust(zoom: 0.5, offsetX: -0.25)
            var right = source
            right.adjust = ClipAdjust(zoom: 0.5, offsetX: 0.25)
            let plan = EditPlan(segments: [CutSegment(source: source, start: r(0), end: r(0.25)),
                                          CutSegment(source: right, start: r(0.75), end: r(1))])
            let out = dir.appendingPathComponent("out\(fps).mov")
            let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: out, container: .mov,
                options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
            XCTAssertTrue(report.ok, report.details.joined(separator: " "))
            let asset = AVURLAsset(url: out)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let range = try await track.load(.timeRange)
            let map = MediaEditIndex(segments: try await track.load(.segments))
            let read = try await CutVerifier.videoFrames(asset: asset, track: track, range: range, origin: range.start, mapping: map)
            let timing = try await CutVerifier.videoTiming(asset: asset, track: track, range: range, origin: range.start, mapping: map)
            XCTAssertEqual(timing.shown, read.shown.map(\.time))
            XCTAssertEqual(timing.hiddenCount, read.hiddenHashes.count)
            XCTAssertEqual(timing.hiddenCount, 0)
            XCTAssertEqual(timing.shown.count, Int(fps / 2))
            for (n, time) in timing.shown.sorted(by: <).enumerated() {
                XCTAssertEqual(time.seconds, Double(n) / Double(fps), accuracy: 0.0001, "fps=\(fps) index=\(n)")
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            for (side, t) in [0.1, 0.4].enumerated() {
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                let image = try await generator.image(at: r(t).cmTime).image
                XCTAssertEqual(image.width, width)
                XCTAssertEqual(image.height, height)
                let ctx = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
                let row = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self).advanced(by: 8 * 16)
                XCTAssertGreaterThan(Int(row[4 + side * 8]), Int(row[12 - side * 8]) + 80)
            }
        }
    }

    func testPositionChangesAtSplitInRenderedFile() async throws {
        let url = try fixture("A1.mov")
        var left = SourceRef(url: url), right = left
        left.adjust = ClipAdjust(zoom: 0.5, offsetX: -0.25)
        right.adjust = ClipAdjust(zoom: 0.5, offsetX: 0.25)
        let plan = EditPlan(segments: [CutSegment(source: left, start: r(1), end: r(2)),
                                      CutSegment(source: right, start: r(2), end: r(3))])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("position-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: out, container: .mov,
            options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.details.joined(separator: " "))
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        frames.appliesPreferredTrackTransform = true
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        for (index, time) in [0.5, 1.5].enumerated() {
            let image = try await frames.image(at: r(time).cmTime).image
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8,
                bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 16))
            let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            var sums = [0, 0]
            for y in 5..<11 {
                for x in 2..<14 {
                    sums[0] += Int(pixels[y * 32 + x])
                    sums[1] += Int(pixels[y * 32 + x + 16])
                }
            }
            XCTAssertGreaterThan(sums[index], sums[1 - index] + 360)
        }
    }

    /// A turned clip cannot be copied: it is re-encoded into the same frame, and the export still verifies.
    func testATurnedAndCroppedClipIsReencodedIntoTheSameFrameAndVerifies() async throws {
        let base = try fixture("A1.mov")
        var source = SourceRef(url: base)
        source.adjust = ClipAdjust(quarterTurns: 1, isFlipped: true, cropLeft: 0.1, cropBottom: 0.2)
        let plan = EditPlan(segments: [CutSegment(source: source, start: r(1), end: r(3))])
        let conform = try await CutExporter.conformedSources(plan: plan, options: ExportOptions())
        XCTAssertEqual(conform, [source], "an adjusted clip is re-encoded even with nothing else asking for it")

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("adjust-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: plan, destination: out, container: .mov, options: ExportOptions(),
                                                                  progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.details.joined(separator: "\n"))
        let original = try await AVURLAsset(url: base).loadTracks(withMediaType: .video).first!.load(.naturalSize)
        let made = try await AVURLAsset(url: out).loadTracks(withMediaType: .video).first!.load(.naturalSize)
        XCTAssertEqual(made, original, "the frame stays the clip's own; the turned picture is fitted inside it")
    }
}
