import AppKit
import XCTest
@testable import StarsUI

final class ProfileGiftBackgroundTests: XCTestCase {
    func testAppearanceChangesInvalidateExistingGiftRows() {
        let standard = GiftRowState(gifts: [], perRowCount: 3, profileCardColor: nil)
        let blue = NSColor(srgbRed: 0.19, green: 0.25, blue: 0.40, alpha: 1)
        let colored = GiftRowState(gifts: [], perRowCount: 3, profileCardColor: blue)
        let otherProfile = GiftRowState(gifts: [], perRowCount: 3, profileCardColor: .purple)

        XCTAssertNotEqual(standard, colored)
        XCTAssertNotEqual(colored, otherProfile)
        XCTAssertEqual(colored, GiftRowState(gifts: [], perRowCount: 3, profileCardColor: blue))
    }
}
