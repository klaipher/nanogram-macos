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
        let metadata = AVMutableMetadataItem()
        metadata.identifier = .quickTimeMetadataTitle
        XCTAssertFalse(StoryCreationSourceLocation.isVideoLocation(metadata))
        metadata.identifier = .quickTimeMetadataLocationISO6709
        XCTAssertTrue(StoryCreationSourceLocation.isVideoLocation(metadata))
        metadata.identifier = .quickTimeUserDataLocationISO6709
        XCTAssertTrue(StoryCreationSourceLocation.isVideoLocation(metadata))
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
