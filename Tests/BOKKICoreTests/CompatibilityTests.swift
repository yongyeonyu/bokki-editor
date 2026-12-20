import CoreMedia
import XCTest
@testable import BOKKICore

final class CompatibilityTests: XCTestCase {
    /// An iPhone-like signature; only the fields a test varies are passed.
    func signature(width: Int = 3840, height: Int = 2160, fps: Double = 60, codec: String = "hvc1", transfer: String = "ITU_R_709_2") -> FormatSignature {
        FormatSignature(codec: codec, width: width, height: height, frameRate: fps, timescale: 600,
                        transfer: transfer, primaries: "ITU_R_709_2", matrix: "ITU_R_709_2", dolbyVisionProfile: nil,
                        transform: [1, 0, 0, 1], codecConfiguration: nil,
                        audio: [.init(codec: "aac ", sampleRate: 48_000, channels: 2)], metadataTracks: 0)
    }

    func testDuplicateSignaturesKeepAllWeightsAndRateToleranceIsNotTransitive() {
        let a = signature(fps: 30), b = signature(fps: 30.05), c = signature(fps: 30.1)
        XCTAssertEqual(Compatibility.referenceIndex(signatures: [a, c, b, b], seconds: [4, 6, 1, 1]), 2)
        XCTAssertEqual(Compatibility.referenceIndex(signatures: [a, c, c], seconds: [5, 3, 3]), 1)
        XCTAssertEqual(Compatibility.referenceIndex(signatures: [a, c, c], seconds: [6, 3, 3]), 0)
    }

    func testTheHighestResolutionClipIsTheReferenceWhateverTheOrderAndLength() {
        // 5 min of 1080p30 and 20 s of 4K60: the join is matched to the 4K60 clip, however little of it there is
        let signatures = [signature(width: 1920, height: 1080, fps: 30), signature()]
        XCTAssertEqual(Compatibility.referenceIndex(signatures: signatures, seconds: [300, 20]), 1)
        XCTAssertEqual(Compatibility.referenceIndex(signatures: signatures.reversed(), seconds: [20, 300]), 0)
    }

    func testEqualResolutionPrefersTheHigherFrameRateThenTheMostFootage() {
        let signatures = [signature(fps: 30), signature(), signature(fps: 30)]
        XCTAssertEqual(Compatibility.referenceIndex(signatures: signatures, seconds: [500, 10, 500]), 1, "the 60 fps clip wins on frame rate")
        // same resolution and frame rate, two formats (HDR vs SDR): the group with more footage wins
        let hdr = signature(transfer: "ITU_R_2100_HLG")
        XCTAssertEqual(Compatibility.referenceIndex(signatures: [signature(), hdr, hdr], seconds: [100, 30, 30]), 0)
        XCTAssertEqual(Compatibility.referenceIndex(signatures: [signature(), hdr, hdr], seconds: [100, 60, 60]), 1)
    }

    func testTieGoesToTheEarliestClip() {
        let signatures = [signature(), signature()]
        XCTAssertEqual(Compatibility.referenceIndex(signatures: signatures, seconds: [10, 10]), 0)
    }

    func testHDRAndSDRAreConformedNotRefused() {
        // a different colour space or dynamic range is converted by the render (tone mapped or lifted into HLG)
        XCTAssertTrue(CompatibilityIssue.colorSpace("ITU_R_2100_HLG", "ITU_R_709_2").isConformable, "HDR next to SDR is conformed")
        XCTAssertTrue(CompatibilityIssue.colorSpace("ITU_R_709_2", "ITU_R_2100_HLG").isConformable, "SDR next to HDR is conformed")
        XCTAssertFalse(CompatibilityIssue.noVideoTrack.isConformable, "a clip without picture still cannot be joined")
    }

    func testSingleFormatNeedsNoReencode() {
        let signatures = [signature(), signature(), signature()]
        XCTAssertEqual(Compatibility.referenceIndex(signatures: signatures, seconds: [1, 2, 3]), 0)
        XCTAssertTrue(signatures[0].issues(comparedWith: signatures[2]).isEmpty)
    }

    func testPlanWeightsCountKeptSecondsPerSource() {
        let a = SourceRef(id: "a"), b = SourceRef(id: "b")
        func t(_ s: Double) -> RationalTime { RationalTime(value: Int64(s * 600), timescale: 600) }
        let plan = EditPlan(segments: [
            CutSegment(source: a, start: t(0), end: t(4)),
            CutSegment(source: b, start: t(0), end: t(10)),
            CutSegment(source: a, start: t(20), end: t(23)),
        ])
        XCTAssertEqual(plan.sourceWeights[a]!, 7, accuracy: 1e-9)
        XCTAssertEqual(plan.sourceWeights[b]!, 10, accuracy: 1e-9)
    }

    func testDifferentColourTransferSplitsTheGroup() {
        // same size/codec/fps, but one clip is HLG (HDR): they must not count as one format group
        let a = signature(), b = signature(transfer: "ITU_R_2100_HLG")
        XCTAssertFalse(a.issues(comparedWith: b).isEmpty)
        XCTAssertEqual(Compatibility.referenceIndex(signatures: [a, b, b], seconds: [10, 6, 6]), 1)
    }

    func testPlanWeightsAreSourceSecondsNotOutputSeconds() {
        let a = SourceRef(id: "a")
        func t(_ s: Double) -> RationalTime { RationalTime(value: Int64(s * 600), timescale: 600) }
        let plan = EditPlan(segments: [CutSegment(source: a, start: t(0), end: t(10), speed: 2)])
        XCTAssertEqual(plan.sourceWeights[a]!, 10, accuracy: 1e-9)       // 10 s of footage, even though it plays for 5 s
    }

    func testStandardFrameRatesMapToTheirExactDurations() {
        XCTAssertEqual(ConformTarget.frameDuration(fps: 30), CMTime(value: 1, timescale: 30), "30 is 30, not 29.97")
        XCTAssertEqual(ConformTarget.frameDuration(fps: 29.97), CMTime(value: 1001, timescale: 30000))
        XCTAssertEqual(ConformTarget.frameDuration(fps: 59.94), CMTime(value: 1001, timescale: 60000))
        XCTAssertEqual(ConformTarget.frameDuration(fps: 60), CMTime(value: 1, timescale: 60))
        XCTAssertEqual(ConformTarget.frameDuration(fps: 24), CMTime(value: 1, timescale: 24))
        XCTAssertEqual(ConformTarget.frameDuration(fps: 23.976), CMTime(value: 1001, timescale: 24000))
        XCTAssertEqual(ConformTarget.frameDuration(fps: 240), CMTime(value: 1, timescale: 240))
    }
}
