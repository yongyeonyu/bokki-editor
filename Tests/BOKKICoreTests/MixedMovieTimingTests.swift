import AVFoundation
import XCTest
@testable import BOKKICore

final class MixedMovieTimingTests: XCTestCase {
    func testRenderedPrefixThenUntrimmedBFrames() async throws {
        let clip = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clips/ui-portrait-rotated.mov")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let plan = EditPlan(segments: [1, 7].map {
            CutSegment(source: clip, start: RationalTime(.zero), end: RationalTime(value: $0, timescale: 1))
        })
        let result = try await CutExporter.exportVerified(plan: plan, destination: url, options: ExportOptions(forceRender: [0]),
                                                          progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(result.report.ok, "\(result.report.failures)")
        XCTAssertEqual(result.options.forceRender, [0])
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let edits = try await XCTUnwrap(tracks.first).load(.segments)
        XCTAssertEqual(edits.count, 1, "A second edit can discard the new decoder settings when seeking")
        let grid = try await FrameGrid.load(url)
        XCTAssertEqual(grid.times, (0..<240).map { CMTime(value: Int64($0), timescale: 30) })
        let reader = AVAssetImageGenerator(asset: asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        for n in [0, 29, 30, 31, 90, 239] {
            let time = CMTime(value: Int64(n), timescale: 30)
            let frame = try await reader.image(at: time)
            XCTAssertEqual(frame.actualTime, time)
        }
    }

    private func words(_ values: UInt32...) -> Data {
        values.reduce(into: Data()) { result, value in
            withUnsafeBytes(of: value.bigEndian) { result.append(contentsOf: $0) }
        }
    }

    private func box(_ name: String, _ content: Data) -> Data {
        words(UInt32(content.count + 8)) + Data(name.utf8) + content
    }

    // Two prefix frames, then three displayed in decode order 0, 2, 1. One tick delay.
    private func movie(delay: UInt32 = 1, lastOffset: UInt32 = 0, sync: UInt32 = 3) -> Data {
        let edit = box("elst", words(0, 2, 2, 0, 65536, 3, 2 + delay, 65536))
        let formats = box("stsd", words(0, 2) + box("avc1", Data()) + box("avc1", Data()))
        var tables = formats + box("stts", words(0, 2, 4, 1, 1, 2))
        tables += box("ctts", words(0, 4, 2, 0, 1, 1, 1, 2, 1, lastOffset))
        tables += box("stss", words(0, 2, 1, sync))
        tables += box("cslg", words(0, 0, 0, 2, 0, 6))
        tables += box("stsz", words(0, 100, 5))
        let media = box("mdhd", words(0, 0, 0, 30, 6)) + box("hdlr", words(0, 0) + Data("vide".utf8))
            + box("minf", box("stbl", tables))
        let track = box("trak", box("edts", edit) + box("mdia", media))
        return box("moov", box("mvhd", words(0, 0, 0, 30, 5)) + track)
    }

    func testOneEditKeepsFileOffsetsAndOnlyRunsOnce() throws {
        let original = movie()
        let fixed = try XCTUnwrap(MixedMovieTiming.normalized(original, copiedFrames: 3))
        XCTAssertEqual(fixed.count, original.count)
        XCTAssertNotNil(fixed.range(of: box("elst", words(0, 1, 5, 1, 65536))))
        XCTAssertNotNil(fixed.range(of: box("ctts", words(0, 4, 2, 1, 1, 1, 1, 2, 1, 0))))
        XCTAssertNil(MixedMovieTiming.normalized(fixed, copiedFrames: 3))
    }

    func testLeavesTrimsDuplicatePTSNonSyncAndMalformedTablesAlone() {
        let original = movie()
        XCTAssertNil(MixedMovieTiming.normalized(original, copiedFrames: 2))
        for invalid in [movie(delay: 0), movie(delay: 2), movie(lastOffset: 1), movie(sync: 4)] {
            XCTAssertNil(MixedMovieTiming.normalized(invalid, copiedFrames: 3))
        }
        for n in original.indices {
            XCTAssertNil(MixedMovieTiming.normalized(original.prefix(n), copiedFrames: 3))
            var corrupted = original
            corrupted[n] = 255
            _ = MixedMovieTiming.normalized(corrupted, copiedFrames: 3)
        }
    }
}
