import XCTest
@testable import TelegramTheme

final class MediaMimeTypesTests: XCTestCase {
    func testPhotoAliasesAndUnknownTypes() {
        XCTAssertEqual(MIMEType("photo.JPG"), "image/jpeg")
        XCTAssertEqual(MIMEType("jpeg", isExt: true), "image/jpeg")
        XCTAssertEqual(MIMEType("PNG", isExt: true), "image/png")
        XCTAssertEqual(MIMEType("no-extension"), "application/octet-stream")
        XCTAssertEqual(MIMEType("nanogram-unknown-test-extension", isExt: true), "application/octet-stream")
    }
}
