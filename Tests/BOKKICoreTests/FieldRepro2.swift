import XCTest
import CoreMedia
@testable import BOKKICore
final class FieldRepro2: XCTestCase {
    func testMix() async throws {
        let d = "/tmp/bokki-full/"
        func r(_ s: Double) -> RationalTime { RationalTime(value: Int64(s * 600), timescale: 600) }
        for speed in [0.25] {
            let plan0 = EditPlan(segments: [CutSegment(source: SourceRef(url: URL(fileURLWithPath: d + "A1mono.mov")), start: r(0), end: r(12), speed: speed)],
                                 overlays: [OverlaySegment(source: SourceRef(url: URL(fileURLWithPath: d + "A2.mov")), start: r(0), end: r(12), outputStart: r(0), style: OverlayStyle(), volume: 0)],
                                 audio: [AudioSegment(source: SourceRef(url: URL(fileURLWithPath: d + "B.mov")), start: r(0), end: r(10), outputStart: r(0), volume: 1, fadeIn: 0, fadeOut: 0)])
            let prepared = try await DissolvePlan.prepare(plan0)
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("r2-\(UUID()).mov"), mixed = FileManager.default.temporaryDirectory.appendingPathComponent("r2m-\(UUID()).mov")
            _ = try await CutExporter.exportAdaptive(plan: prepared.plan, destination: out, container: .mov, options: ExportOptions(conformJoins: true)) { _ in }
            _ = try await AudioMix.apply(exported: out, audio: prepared.plan.audio, to: mixed)
            let rep = try await AudioMix.verify(original: out, mixed: mixed, audio: prepared.plan.audio)
            print("SPEED", speed, "failures", rep.failures, rep.details)
        }
    }
}
