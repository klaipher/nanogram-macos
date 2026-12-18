import Foundation
import TelegramMediaImages
import XCTest

final class MediaImageIdentifierTests: XCTestCase {
    func testImageIOIdentifiersAndExtensions() {
        XCTAssertEqual(MediaImageTypeID.jpeg as String, "public.jpeg")
        XCTAssertEqual(MediaImageTypeID.png as String, "public.png")
        XCTAssertEqual(MediaImageTypeID.tiff as String, "public.tiff")
        XCTAssertEqual(MediaImageTypeID.preferredExtension("public.png"), "png")
        XCTAssertTrue(["jpg", "jpeg"].contains(MediaImageTypeID.preferredExtension("public.jpeg") ?? ""))
        XCTAssertNil(MediaImageTypeID.preferredExtension("org.nanogram.unknown-test-type"))
    }
}
