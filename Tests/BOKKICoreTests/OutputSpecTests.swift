import CoreGraphics
import XCTest
@testable import BOKKICore

final class OutputSpecTests: XCTestCase {
    func testExplicitCodecAndUHD() throws {
        let size = CGSize(width: 2160, height: 3840)
        let codecOnly = try XCTUnwrap(OutputSpec.make(canvas: .original, preset: .original, fit: .fit, reference: size, codec: .hevc))
        XCTAssertEqual(codecOnly.size, size)
        XCTAssertEqual(codecOnly.codec, .hevc)
        let uhd = try XCTUnwrap(OutputSpec.make(canvas: .landscape, preset: .uhd2160, fit: .fit, reference: size, codec: .h264))
        XCTAssertEqual(uhd.size, CGSize(width: 3840, height: 2160))
        XCTAssertEqual(uhd.codec, .h264)
    }

    func testOriginalChoiceChangesNothing() {
        XCTAssertNil(OutputSpec.make(canvas: .original, preset: .original, fit: .fit, reference: CGSize(width: 1920, height: 1080)))
    }

    func testPresetSetsTheShorterSideAndNeverEnlarges() {
        let hd = CGSize(width: 1920, height: 1080)
        let a = OutputSpec.make(canvas: .original, preset: .hd720, fit: .fit, reference: hd)!
        XCTAssertEqual(a.size, CGSize(width: 1280, height: 720))
        let b = OutputSpec.make(canvas: .portrait, preset: .hd1080, fit: .fill, reference: CGSize(width: 1280, height: 720))!
        XCTAssertEqual(b.size, CGSize(width: 720, height: 1280))      // the reference is only 720 on its short side
        XCTAssertEqual(b.fit, .fill)
        let c = OutputSpec.make(canvas: .square, preset: .small, fit: .fit, reference: hd)!
        XCTAssertEqual(c.size, CGSize(width: 480, height: 480))
        let d = OutputSpec.make(canvas: .landscape, preset: .hd1080, fit: .fit, reference: CGSize(width: 2160, height: 3840))!
        XCTAssertEqual(d.size, CGSize(width: 1920, height: 1080))
    }

    func testFillCoversTheFrameAndFitStaysInside() {
        let wide = CGSize(width: 1920, height: 1080), frame = CGSize(width: 1080, height: 1080)
        let fit = JoinLayout.transform(naturalSize: wide, preferredTransform: .identity, targetNaturalSize: frame, targetTransform: .identity)
        let fill = JoinLayout.transform(naturalSize: wide, preferredTransform: .identity, targetNaturalSize: frame, targetTransform: .identity, fill: true)
        let fitted = CGRect(origin: .zero, size: wide).applying(fit), filled = CGRect(origin: .zero, size: wide).applying(fill)
        XCTAssertEqual(fitted.width, 1080, accuracy: 0.01)
        XCTAssertEqual(filled.height, 1080, accuracy: 0.01)
        XCTAssertGreaterThan(filled.width, 1080)
        XCTAssertEqual(filled.midX, 540, accuracy: 0.01)               // centred, so the crop is even on both sides
    }
}

final class FrameRateSpecTests: XCTestCase {
    func testInheritedHighRatesKeepExactFrameSteps() {
        for (fps, ticks) in [(120000.0 / 1001, Int32(120000)), (120.0, 600), (240.0, 1200)] {
            XCTAssertEqual(ConformTarget.renderClock(chosen: nil, nominal: fps, source: 600), ticks)
        }
        XCTAssertEqual(ConformTarget.renderClock(chosen: 30, nominal: 240, source: 600), 600)
        XCTAssertEqual(ConformTarget.renderClock(chosen: nil, nominal: 24, source: 600), 600)
    }

    func testFrameRateAloneMakesASpec() {
        let reference = CGSize(width: 1080, height: 1920)
        XCTAssertNil(OutputSpec.make(canvas: .original, preset: .original, fit: .fit, reference: reference))
        let spec = OutputSpec.make(canvas: .original, preset: .original, fit: .fit, reference: reference, frameRate: 29.97)
        XCTAssertEqual(spec?.frameRate, 29.97)
        XCTAssertEqual(spec?.width, 1080); XCTAssertEqual(spec?.height, 1920)
    }
}

extension OutputSpecTests {
    func testSocialFrameRatios() throws {
        let reference = CGSize(width: 1920, height: 1080)
        for (shape, height) in [(OutputSpec.Canvas.fourFive, 1350), (.threeFour, 1440), (.portrait, 1920)] {
            let output = try XCTUnwrap(OutputSpec.make(canvas: shape, preset: .hd1080, fit: .fit, reference: reference))
            XCTAssertEqual(output.width, 1080)
            XCTAssertEqual(output.height, height)
        }
    }
}
