import XCTest
@testable import HiddenChats

final class HiddenChatsSlotTimesTests: XCTestCase {
    func testTimesWithinASecondAreUniform() {
        XCTAssertTrue(HiddenChatsSlotTimes.isUniform([100, 100.2, 100.9]))
        XCTAssertTrue(HiddenChatsSlotTimes.isUniform([]))
    }

    func testOneNewerFileIsUneven() {
        XCTAssertFalse(HiddenChatsSlotTimes.isUniform([100, 100.1, 7300]))
    }

    func testUnevenTimesRefreshNowAndUniformTimesDefer() {
        XCTAssertEqual(HiddenChatsEntry.launchRefreshDelay(forModificationTimes: [100, 7300]), 0)
        XCTAssertEqual(HiddenChatsEntry.launchRefreshDelay(forModificationTimes: [100, 100.3]), HiddenChatsEntry.launchRefreshDelay)
    }
}
