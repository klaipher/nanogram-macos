import XCTest
@testable import TelegramUtils

final class UpdateTextEntityTests: XCTestCase {
    func testHeadingLengthUsesUTF16Offsets() {
        XCTAssertEqual(updateTextHeadingRange("😀 Є\u{301}\nBody"), 0 ..< 5)
        XCTAssertEqual(updateTextHeadingRange("Title\nBody"), 0 ..< 5)
        XCTAssertEqual(updateTextHeadingRange("\nBody"), 0 ..< 0)
        XCTAssertNil(updateTextHeadingRange("No separator"))
    }
}
