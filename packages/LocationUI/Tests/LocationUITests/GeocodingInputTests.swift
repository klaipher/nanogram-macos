import XCTest
import SwiftSignalKit
@testable import LocationUI

final class GeocodingInputTests: XCTestCase {
    func testEmptyAddressReturnsNoResultAndCompletes() {
        var replies = 0
        var finished = false
        let query = geocodeLocation(address: "  \n\t ").start(next: { value in
            XCTAssertNil(value)
            replies += 1
        }, completed: { finished = true })
        defer { query.dispose() }
        XCTAssertEqual(replies, 1)
        XCTAssertTrue(finished)
    }
}
