import XCTest
import Postbox
import TelegramCore
@testable import ChatListUI

final class ChatListFirstDisplayTests: XCTestCase {
    func testLoadingPlaceholderIsNotReady() {
        XCTAssertFalse(ChatListReadiness.isReady(isLoading: true, hasContent: false))
    }

    func testContentIsReadyEvenWhileStillLoading() {
        XCTAssertTrue(ChatListReadiness.isReady(isLoading: true, hasContent: true))
    }

    func testDefinitivelyEmptyIsReady() {
        XCTAssertTrue(ChatListReadiness.isReady(isLoading: false, hasContent: false))
    }

    func testForumListsFallBackSooner() {
        let forumPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))
        XCTAssertEqual(ChatListReadiness.fallbackDelay(mode: .forum(forumPeerId, false, false)), ChatListReadiness.forumFallbackDelay)
        XCTAssertEqual(ChatListReadiness.fallbackDelay(mode: .savedMessagesChats(peerId: forumPeerId)), ChatListReadiness.forumFallbackDelay)
        XCTAssertEqual(ChatListReadiness.fallbackDelay(mode: .plain), ChatListReadiness.defaultFallbackDelay)
        XCTAssertLessThan(ChatListReadiness.forumFallbackDelay, ChatListReadiness.defaultFallbackDelay)
    }

    func testPendingForumPushCancelsOnOtherPeerOrFolderChange() {
        let forumPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))
        let otherPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
        let forum: PeerListMode = .forum(forumPeerId, false, false)
        XCTAssertTrue(ChatListPendingPushPolicy.cancels(pendingMode: forum, newLocationPeerId: otherPeerId, folderChanged: false))
        XCTAssertFalse(ChatListPendingPushPolicy.cancels(pendingMode: forum, newLocationPeerId: forumPeerId, folderChanged: false))
        XCTAssertFalse(ChatListPendingPushPolicy.cancels(pendingMode: forum, newLocationPeerId: nil, folderChanged: false))
        XCTAssertTrue(ChatListPendingPushPolicy.cancels(pendingMode: forum, newLocationPeerId: nil, folderChanged: true))
        XCTAssertTrue(ChatListPendingPushPolicy.cancels(pendingMode: .savedMessagesChats(peerId: forumPeerId), newLocationPeerId: otherPeerId, folderChanged: false))
        XCTAssertFalse(ChatListPendingPushPolicy.cancels(pendingMode: .folder(.archive), newLocationPeerId: otherPeerId, folderChanged: true))
    }
}
