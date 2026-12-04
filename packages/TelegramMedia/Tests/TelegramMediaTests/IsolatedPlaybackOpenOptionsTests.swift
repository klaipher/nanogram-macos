import XCTest
@testable import TelegramMedia

final class IsolatedPlaybackOpenOptionsTests: XCTestCase {
    func testSwitchOffAsksTheServiceForTheStockDecoder() {
        let options = isolatedPlaybackOpenOptions(enabled: false)
        XCTAssertEqual(options.opusComplexity, 0)
        XCTAssertFalse(options.opusBandwidthExtension)
        XCTAssertTrue(options.wire.isEmpty)
    }

    func testSwitchOnAsksTheServiceForNoLaceAndBandwidthExtension() {
        let options = isolatedPlaybackOpenOptions(enabled: true)
        XCTAssertEqual(options.opusComplexity, 7)
        XCTAssertTrue(options.opusBandwidthExtension)
        XCTAssertFalse(options.wire.isEmpty)
    }
}
