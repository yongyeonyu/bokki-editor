import AVFoundation
import CoreImage
import XCTest
@testable import BOKKICore

/// Every transition style renders the overlap only, with exactly the planned frames, and looks like what it says.
final class TransitionStyleTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-transitions/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }
    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }

    /// Mean brightness (0…255) of the frame at `time`.
    private func brightness(_ url: URL, at time: CMTime) async throws -> Double {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: time).image
        let ci = CIImage(cgImage: image)
        let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)])!
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(filter.outputImage!, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / 3
    }

    private func render(_ style: TransitionStyle) async throws -> (URL, PreparedPlan) {
        let a = SourceRef(url: try fixture("A1.mov")), b = SourceRef(url: try fixture("B.mov"))
        var first = CutSegment(source: a, start: r(0), end: r(2), transitionOut: 0.6)
        first.transitionStyle = style
        let plan = try await EditPlan(segments: [first, CutSegment(source: b, start: r(0), end: r(2))]).snappedToFrames()
        let prepared = try await DissolvePlan.prepare(plan)
        guard let clip = prepared.plan.segments.first(where: { $0.prerendered }), let url = clip.source.url else {
            prepared.cleanup(); XCTFail("\(style): no transition clip"); throw XCTSkip("no clip")
        }
        return (url, prepared)
    }

    func testEveryStyleRendersTheOverlap() async throws {
        for style in TransitionStyle.allCases {
            let (url, prepared) = try await render(style)
            defer { prepared.cleanup() }
            let length = try await AVURLAsset(url: url).load(.duration).seconds
            XCTAssertEqual(length, 0.6, accuracy: 0.05, "\(style): the transition clip is the overlap")
        }
    }

    func testFadesPassThroughBlackAndWhite() async throws {
        let (black, b1) = try await render(.fadeBlack)
        defer { b1.cleanup() }
        let (white, b2) = try await render(.fadeWhite)
        defer { b2.cleanup() }
        let middle = CMTime(seconds: 0.3, preferredTimescale: 600)
        let dark = try await brightness(black, at: middle), light = try await brightness(white, at: middle)
        XCTAssertLessThan(dark, 40, "fade black is dark halfway (\(dark))")
        XCTAssertGreaterThan(light, 215, "fade white is light halfway (\(light))")
    }

    func testTheStyleSurvivesSavingAndReachesThePlan() throws {
        var p = EditProject(name: "t")
        let clip = ClipRef(assetIdentifier: "x", filename: "x.MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                           duration: RationalTime(value: 6000, timescale: 600))
        p.addClip(clip); p.addClip(clip)
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        try p.setTransitionStyle(.wipe, afterCutID: p.cuts[0].id)
        let back = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.cuts[0].transitionStyle, .wipe)
        let plan = try back.editPlan(sourceURL: { URL(fileURLWithPath: "/tmp/\($0.filename)") })
        XCTAssertEqual(plan.segments[0].transitionStyle, .wipe)
        try p.setTransitionStyle(.dissolve, afterCutID: p.cuts[0].id)
        XCTAssertNil(p.cuts[0].transitionStyle, "a dissolve is stored as no style, like older projects")
    }
}
