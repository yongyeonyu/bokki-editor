import XCTest
@testable import EditorAgent

final class DevicePINTests: XCTestCase {
    func testConfirmation() throws {
        let input = String(repeating: "1", count: 6)
        XCTAssertFalse(DevicePIN.valid(String(input.dropFirst())))
        XCTAssertFalse(DevicePIN.valid(input + "0"))
        XCTAssertFalse(DevicePIN.valid("１２３４５６"))
        XCTAssertThrowsError(try DevicePIN(input, repeatValue: String(repeating: "3", count: 6), account: UUID()))
        let record = try DevicePIN(input, repeatValue: input, account: UUID())
        XCTAssertNil(record.faceState)
        XCTAssertTrue(record.keys.isEmpty)
    }
    func testRetryAfterReload() throws {
        let input = String(repeating: "0", count: 6)
        let time = Date()
        var record = try DevicePIN(input, repeatValue: input, account: UUID())
        for _ in 0..<5 {
            XCTAssertFalse(try record.verify(String(repeating: "2", count: 6), now: time))
        }
        var restored = try JSONDecoder().decode(DevicePIN.self, from: JSONEncoder().encode(record))
        XCTAssertThrowsError(try restored.verify(input, now: time))
        XCTAssertTrue(try restored.verify(input, now: time.addingTimeInterval(31)))
        XCTAssertEqual(restored.attempts, 0)
    }
}

import BOKKIBYOA
extension DevicePINTests {
    func testManagerLinkOnlyContainsProduct() throws {
        let link = try XCTUnwrap(BYOAManagement.openURL(product: "editor"))
        XCTAssertEqual(link.absoluteString, "bokkibyoa://manage/editor")
        XCTAssertEqual(BYOAManagement.product(from: link), "editor")
        XCTAssertNil(BYOAManagement.openURL(product: "editor?extra"))
    }
}

extension DevicePINTests {
    func testOfferingRequiresEveryGate() {
        for flags in 0..<8 {
            XCTAssertEqual(RestorePolicy.canOffer(local: flags & 1 != 0, external: flags & 2 != 0,
                                                  authenticated: flags & 4 != 0), flags == 7)
        }
    }
}
