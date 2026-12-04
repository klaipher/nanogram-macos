import XCTest
import Postbox
import TelegramCore
import Localization
@testable import ChatUI

final class ChatSendFailureTests: XCTestCase {
    override func setUp() {
        super.setUp()
        applyMacEnglishStrings()
    }

    func testStarsBalanceTooLowOffersTopUpWithSpecificText() {
        let failure = ChatSendFailure(code: "BALANCE_TOO_LOW", peer: nil)

        XCTAssertTrue(failure.opensStarsTopUp)
        XCTAssertEqual(failure.text, strings().starListSpendTopupUnavailable)
        XCTAssertNotEqual(failure.text, strings().chatSendFailureGeneric)
        XCTAssertFalse(failure.offersSpamBot)
        XCTAssertTrue(failure.allowsRetry)
    }

    func testOtherFailuresDoNotOfferTopUp() {
        for code in ["PEER_FLOOD", "SLOWMODE_WAIT_10", "CHAT_WRITE_FORBIDDEN", "internal", "SOME_NEW_ERROR"] {
            XCTAssertFalse(ChatSendFailure(code: code, peer: nil).opensStarsTopUp, code)
        }
    }
}
