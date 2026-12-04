import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import NewsUI

final class NewsForYouWindowTests: XCTestCase {
    private let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func messageId(_ id: Int32) -> MessageId {
        return MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func entry(_ id: Int32, groupingKey: Int64? = nil) -> EngineFeedEntry {
        return EngineFeedEntry(position: EngineFeedPosition(date: 1_000 + id, peerId: self.channel, id: id), messageIds: [self.messageId(id)], groupingKey: groupingKey)
    }

    private func key(_ entry: EngineFeedEntry) -> AnyHashable {
        return AnyHashable(newsPostIdentity(entry))
    }

    func testABlockOutsideTheWindowAddsNoneOnTop() {
        let first = self.entry(2)
        XCTAssertEqual(newsForYouItemsShowingInterests([.post(first)], hasBlockOutside: true), [.post(first)])
        XCTAssertEqual(newsForYouItemsShowingInterests([.post(first)], hasBlockOutside: false), [.interests, .post(first)])
    }

    func testTheWindowKeepsOneInterestsBlockWhereTheServerPutIt() {
        let first = self.entry(2)
        let second = self.entry(1)
        XCTAssertEqual(newsForYouItemsShowingInterests([.post(first), .interests, .post(second), .interests], hasBlockOutside: false), [.post(first), .interests, .post(second)])
        XCTAssertEqual(newsForYouItemsShowingInterests([.post(first), .interests], hasBlockOutside: true), [.post(first), .interests])
    }

    func testPostIdentitiesSkipTheInterestsBlock() {
        let first = self.entry(2)
        let album = self.entry(1, groupingKey: 9)
        XCTAssertEqual(newsForYouPostIdentities([.post(first), .interests, .post(album)]), [newsPostIdentity(first), newsPostIdentity(album)])
        XCTAssertEqual(newsPostIdentity(album), "album_\(self.channel.toInt64())_9")
        XCTAssertTrue(newsForYouPostIdentities([.interests]).isEmpty)
    }

    func testPostsARefreshPutAboveTheWindowAreTheNewOnes() {
        let old = [self.entry(5), self.entry(4)].map(self.key)
        let shown = [self.entry(3), self.entry(2)].map(self.key)
        let new = [self.entry(9), self.entry(8)].map(self.key)
        let known = Set(old + shown)
        XCTAssertEqual(newsForYouPrependedPostIds(new + old + shown, known: known), Set(new))
        XCTAssertEqual(newsForYouPrependedPostIds(old + shown, known: known), [])
        XCTAssertEqual(newsForYouPrependedPostIds(old + shown, known: Set(shown)), Set(old))
    }

    func testThePillCountsAPostWaitingAboveTheWindow() {
        let above = self.key(self.entry(10))
        let shown = self.key(self.entry(1))
        var unseen = NewsForYouUnseenPosts()
        unseen.add([above])
        XCTAssertTrue(unseen.hasPostsAbove(rows: [shown], firstVisible: 0, firstFullyVisible: 0, atTop: true, above: [above]))
        XCTAssertFalse(unseen.isEmpty)

        var atTop = NewsForYouUnseenPosts()
        atTop.add([shown])
        XCTAssertFalse(atTop.hasPostsAbove(rows: [shown], firstVisible: 0, firstFullyVisible: 0, atTop: true, above: []))
        XCTAssertTrue(atTop.isEmpty)
    }

    func testAPostAboveTheWindowStaysUnseenUntilItIsAFullyVisibleRow() {
        let waiting = self.key(self.entry(10))
        let restored = self.key(self.entry(9))
        let shown = self.key(self.entry(1))
        var unseen = NewsForYouUnseenPosts()
        unseen.add([waiting, restored])
        XCTAssertTrue(unseen.hasPostsAbove(rows: [restored, shown], firstVisible: 1, firstFullyVisible: 1, atTop: false, above: [waiting]))
        XCTAssertTrue(unseen.hasPostsAbove(rows: [waiting, restored, shown], firstVisible: 1, firstFullyVisible: 1, atTop: false, above: []))
        XCTAssertFalse(unseen.hasPostsAbove(rows: [waiting, restored, shown], firstVisible: 0, firstFullyVisible: 0, atTop: false, above: []))
        XCTAssertTrue(unseen.isEmpty)
    }

    func testTheReadingPositionIsTheTopmostRowOnScreen() {
        let viewport = CGRect(x: 0.0, y: 100.0, width: 100.0, height: 400.0)
        let rows: [(index: Int, frame: CGRect)] = [
            (index: 3, frame: CGRect(x: 0.0, y: 150.0, width: 100.0, height: 100.0)),
            (index: 1, frame: CGRect(x: 0.0, y: -50.0, width: 100.0, height: 100.0)),
            (index: 2, frame: CGRect(x: 0.0, y: 50.0, width: 100.0, height: 100.0)),
            (index: 9, frame: CGRect(x: 0.0, y: 600.0, width: 100.0, height: 100.0))
        ]
        XCTAssertEqual(newsTopmostVisibleRowIndex(rows: rows, viewport: viewport), 2)
        XCTAssertNil(newsTopmostVisibleRowIndex(rows: [], viewport: viewport))
    }

    func testALoadMoreThatDropsRowsAboveTheScreenIsSeen() {
        let rows = [self.entry(9), self.entry(8), self.entry(7), self.entry(6)].map(self.key)
        let batch = [self.entry(5), self.entry(4)].map(self.key)
        XCTAssertTrue(newsRowsDroppedAbove(left: rows, right: Array(rows.dropFirst(2)) + batch))
        XCTAssertFalse(newsRowsDroppedAbove(left: rows, right: rows + batch))
        XCTAssertFalse(newsRowsDroppedAbove(left: rows, right: batch + rows))
        XCTAssertFalse(newsRowsDroppedAbove(left: rows, right: Array(rows.prefix(2))))
        XCTAssertFalse(newsRowsDroppedAbove(left: rows, right: batch))
        XCTAssertFalse(newsRowsDroppedAbove(left: [], right: batch))
    }

    func testTheTopEdgeAsksOncePerWindowAndReadingPosition() {
        var gate = NewsForYouLoadAboveGate()
        let first = self.key(self.entry(5))
        XCTAssertFalse(gate.shouldAsk(hasItemsAbove: false, firstItem: first, readingPosition: self.messageId(5)))
        XCTAssertTrue(gate.shouldAsk(hasItemsAbove: true, firstItem: first, readingPosition: self.messageId(5)))
        XCTAssertFalse(gate.shouldAsk(hasItemsAbove: true, firstItem: first, readingPosition: self.messageId(5)))
        XCTAssertTrue(gate.shouldAsk(hasItemsAbove: true, firstItem: first, readingPosition: self.messageId(4)))
        let restored = self.key(self.entry(9))
        XCTAssertTrue(gate.shouldAsk(hasItemsAbove: true, firstItem: restored, readingPosition: self.messageId(4)))
        XCTAssertFalse(gate.shouldAsk(hasItemsAbove: true, firstItem: restored, readingPosition: self.messageId(4)))
    }

    func testTheTopEdgeAsksAgainOnceTheWindowHadNothingAbove() {
        var gate = NewsForYouLoadAboveGate()
        let first = self.key(self.entry(5))
        XCTAssertTrue(gate.shouldAsk(hasItemsAbove: true, firstItem: first, readingPosition: nil))
        XCTAssertFalse(gate.shouldAsk(hasItemsAbove: false, firstItem: first, readingPosition: nil))
        XCTAssertTrue(gate.shouldAsk(hasItemsAbove: true, firstItem: first, readingPosition: nil))
    }

    func testAddedFlushesItsReadMarkOnlyWhenItStopsBeingRead() {
        var flush = NewsAddedReadFlush()
        XCTAssertFalse(flush.update(isBeingRead: false))
        XCTAssertFalse(flush.update(isBeingRead: true))
        XCTAssertFalse(flush.update(isBeingRead: true))
        XCTAssertTrue(flush.update(isBeingRead: false))
        XCTAssertFalse(flush.update(isBeingRead: false))
    }

    func testAddedIsReadOnlyWhenShownSelectedAndInFront() {
        XCTAssertTrue(newsAddedIsBeingRead(isShown: true, isSearchActive: false, isAddedSelected: true, applicationIsActive: true, windowIsKey: true, windowIsVisible: true))
        XCTAssertFalse(newsAddedIsBeingRead(isShown: false, isSearchActive: false, isAddedSelected: true, applicationIsActive: true, windowIsKey: true, windowIsVisible: true))
        XCTAssertFalse(newsAddedIsBeingRead(isShown: true, isSearchActive: true, isAddedSelected: true, applicationIsActive: true, windowIsKey: true, windowIsVisible: true))
        XCTAssertFalse(newsAddedIsBeingRead(isShown: true, isSearchActive: false, isAddedSelected: false, applicationIsActive: true, windowIsKey: true, windowIsVisible: true))
        XCTAssertFalse(newsAddedIsBeingRead(isShown: true, isSearchActive: false, isAddedSelected: true, applicationIsActive: false, windowIsKey: true, windowIsVisible: true))
        XCTAssertFalse(newsAddedIsBeingRead(isShown: true, isSearchActive: false, isAddedSelected: true, applicationIsActive: true, windowIsKey: false, windowIsVisible: true))
        XCTAssertFalse(newsAddedIsBeingRead(isShown: true, isSearchActive: false, isAddedSelected: true, applicationIsActive: true, windowIsKey: true, windowIsVisible: false))
    }
}
