import AVFoundation
import XCTest
@testable import ChatHistoryModel

final class AudioFileDurationTests: XCTestCase {
    func testInvalidDurationsNeverReachIntegerConversion() {
        for time in [CMTime.invalid, .indefinite, .positiveInfinity, .negativeInfinity, CMTime(value: -1, timescale: 1), CMTime(value: Int64(Int32.max) + 1, timescale: 1)] {
            XCTAssertEqual(audioFileDuration(time), 0)
        }
        XCTAssertEqual(audioFileDuration(CMTime(value: 42, timescale: 10)), 4)
    }
}
