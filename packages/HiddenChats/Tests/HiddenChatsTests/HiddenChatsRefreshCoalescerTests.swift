import XCTest
@testable import HiddenChats

final class HiddenChatsRefreshCoalescerTests: XCTestCase {
    func testRequestsBeforeTheRefreshStartsCollapseToOne() {
        let coalescer = HiddenChatsRefreshCoalescer()
        XCTAssertTrue(coalescer.claim())
        XCTAssertFalse(coalescer.claim())
        XCTAssertFalse(coalescer.claim())
    }

    func testARequestAfterTheRefreshStartedQueuesANewOne() {
        let coalescer = HiddenChatsRefreshCoalescer()
        XCTAssertTrue(coalescer.claim())
        coalescer.begin()
        XCTAssertTrue(coalescer.claim())
    }
}
