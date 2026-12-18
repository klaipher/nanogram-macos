import Foundation
import XCTest
@testable import TelegramTheme

final class PaletteEncodingTests: XCTestCase {
    func testThemeTextRetainsEncodingDetection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let text = "name = Вечір\n"
        for encoding in [String.Encoding.utf8, .utf16] {
            try text.write(to: url, atomically: true, encoding: encoding)
            XCTAssertEqual(try paletteSourceText(at: url), text)
        }
    }
}
