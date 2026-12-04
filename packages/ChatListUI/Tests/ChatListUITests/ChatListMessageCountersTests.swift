import XCTest
import Postbox
import TelegramCore
import ChatUI
@testable import ChatListUI

final class ChatListMessageCountersTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(100))

    func testChatRowShowsTheChatCounters() {
        XCTAssertEqual(chatListMessageCounterThread(peerId: peerId, threadId: nil, isChatListEntry: true, isSavedMessages: false), MessageCounterThread(peerId: peerId, threadId: nil))
    }

    func testTopicRowShowsTheTopicCounters() {
        XCTAssertEqual(chatListMessageCounterThread(peerId: peerId, threadId: 7, isChatListEntry: true, isSavedMessages: false), MessageCounterThread(peerId: peerId, threadId: 7))
    }

    func testSavedMessagesRowsShowNoConfirmableCounters() {
        XCTAssertNil(chatListMessageCounterThread(peerId: peerId, threadId: 300, isChatListEntry: true, isSavedMessages: true))
    }

    func testRowsWithoutAChatListEntryOrPeerShowNoCounters() {
        XCTAssertNil(chatListMessageCounterThread(peerId: peerId, threadId: nil, isChatListEntry: false, isSavedMessages: false))
        XCTAssertNil(chatListMessageCounterThread(peerId: nil, threadId: nil, isChatListEntry: true, isSavedMessages: false))
    }
}
