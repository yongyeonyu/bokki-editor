import EditorAgent
import XCTest

final class CaptionRequestTests: XCTestCase {
    func testContextAndUntrustedResponse() throws {
        let request = try CaptionRequest(.translate("ja"), lines: ["hello", "bye"])
        XCTAssertEqual(try request.validated(#"["こんにちは","またね"]"#), ["こんにちは", "またね"])
        XCTAssertThrowsError(try request.validated(#"["missing"]"#))
        XCTAssertThrowsError(try request.validated(#"["","empty"]"#))
        XCTAssertThrowsError(try request.validated(#"{"text":"unexpected"}"#))
    }

    func testRejectInvalidTargetAndLargeTranscriptsWithoutTruncation() {
        XCTAssertThrowsError(try CaptionRequest(.proofread, lines: [String(repeating: "예", count: 3000)]))
        XCTAssertThrowsError(try CaptionRequest(.translate("other"), lines: ["abc"]))
        XCTAssertThrowsError(try CaptionRequest(.summarize, lines: []))
    }
}
