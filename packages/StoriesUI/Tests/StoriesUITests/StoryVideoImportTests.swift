import AVFoundation
import XCTest
@testable import StoriesUI

final class StoryVideoImportTests: XCTestCase {
    func testInvalidCoverFallsBackToStartAndValidTimeKeepsPrecision() {
        XCTAssertEqual(StoryVideoImport.cover(.nan), .zero)
        XCTAssertEqual(StoryVideoImport.cover(.infinity), .zero)
        XCTAssertEqual(StoryVideoImport.cover(-1), .zero)
        XCTAssertEqual(StoryVideoImport.cover(0.5), CMTime(value: 300, timescale: 600))
    }

    func testUnrelatedTagsDoNotSupplyLocation() {
        XCTAssertFalse(StoryCreationSourceLocation.isVideoLocation(identifier: .quickTimeMetadataTitle, commonKey: .commonKeyTitle))
        XCTAssertFalse(StoryCreationSourceLocation.isVideoLocation(identifier: nil, commonKey: nil))
        XCTAssertTrue(StoryCreationSourceLocation.isVideoLocation(identifier: .quickTimeMetadataLocationISO6709, commonKey: nil))
        XCTAssertTrue(StoryCreationSourceLocation.isVideoLocation(identifier: .quickTimeUserDataLocationISO6709, commonKey: nil))
        XCTAssertTrue(StoryCreationSourceLocation.isVideoLocation(identifier: nil, commonKey: .commonKeyLocation))
    }

    func testEmptyAssetFinishesOnceWithoutFrame() {
        let result = expectation(description: "empty asset")
        result.assertForOverFulfill = true
        let cancel = StoryVideoImport.start(asset: AVMutableComposition(), coverTime: 0, location: nil) { value in
            XCTAssertNil(value)
            result.fulfill()
        }
        wait(for: [result], timeout: 5)
        cancel()
    }
}
