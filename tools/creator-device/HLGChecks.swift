import AVFoundation
import XCTest
@testable import BOKKICore

extension CameraInteropTests {
    func test4kHLGTwoCuts() async throws {
        let url = try XCTUnwrap(Bundle(for: CameraInteropTests.self).url(forResource: "camera-4k", withExtension: "mov"))
        let grid = try await FrameGrid.load(url)
        XCTAssertEqual(grid.count, 90)
        let source = SourceRef(url: url)
        let plan = EditPlan(segments: [0,60].map { n in
            CutSegment(source: source, start: RationalTime(grid.times[n]), end: RationalTime(n == 0 ? grid.times[30] : grid.end))
        })
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: dest) }
        var opts = ExportOptions()
        opts.copyOnly = true
        opts.requireCleanCuts = true
        let result = try await CutExporter.exportVerified(plan: plan, destination: dest, options: opts, provider: FileSourceProvider(grids: [source:grid]), progress: {_ in}, verifyProgress: {_ in})
        XCTAssertTrue(result.report.ok, result.report.failures.description)
        let check = try await FrameGrid.load(dest)
        XCTAssertEqual(check.times, Array(grid.times.prefix(60)))
        let tracks = try await AVURLAsset(url: dest).loadTracks(withMediaType: .video)
        let formats = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
        let fmt = try XCTUnwrap(formats.first)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(fmt).width, 3840)
        XCTAssertEqual(CMFormatDescriptionGetExtension(fmt, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
    }
}
