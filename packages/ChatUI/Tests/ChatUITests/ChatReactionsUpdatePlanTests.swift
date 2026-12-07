import Cocoa
import XCTest
@testable import ChatUI

final class ChatReactionsUpdatePlanTests: XCTestCase {
    // The row re-measures the same ChatReactionsLayout in place on resize; the view must still re-frame chips.
    func testSameLayoutObjectStillRelayouts() {
        XCTAssertEqual(ChatReactionsUpdatePlan.make(sameLayoutObject: true, viewCount: 3, reactionCount: 3), .relayoutOnly)
    }

    func testDifferentLayoutOrCountRebuilds() {
        XCTAssertEqual(ChatReactionsUpdatePlan.make(sameLayoutObject: false, viewCount: 3, reactionCount: 3), .rebuild)
        XCTAssertEqual(ChatReactionsUpdatePlan.make(sameLayoutObject: true, viewCount: 2, reactionCount: 3), .rebuild)
    }
}
