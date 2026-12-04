import XCTest
import AppKit
import Postbox
import TelegramCore
import TelegramContext
@testable import ChatUI

final class VisibleMessageCountersTests: XCTestCase {
    private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(100))
    private let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(200))

    private final class Recorder {
        var threads: [(Int, [MessageCounterThread])] = []
        var shown: [(Int, Bool)] = []
        var ended: [Int] = []

        func make() -> VisibleMessageCounters {
            return VisibleMessageCounters(updateThreads: { id, threads in
                self.threads.append((id, threads))
            }, updateShown: { id, isShown in
                self.shown.append((id, isShown))
            }, end: { id in
                self.ended.append(id)
            })
        }
    }

    private func thread(forum: Bool, threadId: Int64 = 7) -> ChatLocation {
        return .thread(ChatReplyThreadMessage(peerId: channelId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: forum, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
    }

    func testChatShowsItsOwnCounters() {
        XCTAssertEqual(chatMessageCounterThreads(location: .peer(userId), hidesCounters: false), [MessageCounterThread(peerId: userId, threadId: nil)])
    }

    func testForumTopicShowsTheTopicCounters() {
        XCTAssertEqual(chatMessageCounterThreads(location: thread(forum: true), hidesCounters: false), [MessageCounterThread(peerId: channelId, threadId: 7)])
    }

    func testCommentThreadsAndSavedChatsShowNoConfirmableCounters() {
        XCTAssertEqual(chatMessageCounterThreads(location: thread(forum: false), hidesCounters: false), [])
        XCTAssertEqual(chatMessageCounterThreads(location: .makeSaved(userId, peerId: channelId), hidesCounters: false), [])
        XCTAssertEqual(chatMessageCounterThreads(location: .makeSaved(userId, peerId: channelId, isMonoforum: true), hidesCounters: false), [])
    }

    func testHiddenCountersReportNothing() {
        XCTAssertEqual(chatMessageCounterThreads(location: .peer(userId), hidesCounters: true), [])
        XCTAssertEqual(chatMessageCounterThreads(location: thread(forum: true), hidesCounters: true), [])
    }

    func testThreadsAreReportedOnlyWhenTheyChange() {
        let recorder = Recorder()
        let counters = recorder.make()
        let chat = [MessageCounterThread(peerId: userId, threadId: nil)]
        counters.update(threads: chat)
        counters.update(threads: chat)
        XCTAssertEqual(recorder.threads.count, 1)
        counters.update(threads: [MessageCounterThread(peerId: channelId, threadId: 7)])
        XCTAssertEqual(recorder.threads.count, 2)
        XCTAssertEqual(recorder.threads.last?.1, [MessageCounterThread(peerId: channelId, threadId: 7)])
        counters.update(threads: [])
        XCTAssertEqual(recorder.threads.count, 3)
        XCTAssertEqual(recorder.threads.last?.1, [])
    }

    private func offscreenWindow(containing view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    func testStartsHiddenAndIsShownOnlyWhileAppearedInAVisibleWindow() {
        let recorder = Recorder()
        let counters = recorder.make()
        XCTAssertFalse(counters.isShown)
        counters.updatePresence(isAppeared: true, isWindowVisible: false)
        XCTAssertTrue(recorder.shown.isEmpty)
        counters.updatePresence(isAppeared: true, isWindowVisible: true)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true])
        counters.updatePresence(isAppeared: true, isWindowVisible: true)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true])
        counters.updatePresence(isAppeared: true, isWindowVisible: false)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true, false])
        counters.updatePresence(isAppeared: false, isWindowVisible: true)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true, false])
        counters.updatePresence(isAppeared: true, isWindowVisible: true)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true, false, true])
    }

    func testAppearingBeforeTheViewIsInAWindowShows() {
        let recorder = Recorder()
        let counters = recorder.make()
        counters.appeared(in: NSView())
        XCTAssertTrue(counters.isShown)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true])
    }

    func testDisappearingHides() {
        let recorder = Recorder()
        let counters = recorder.make()
        counters.appeared(in: NSView())
        counters.disappeared()
        XCTAssertFalse(counters.isShown)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true, false])
        counters.disappeared()
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true, false])
    }

    func testDisappearingBeforeAppearingReportsNothing() {
        let recorder = Recorder()
        var counters: VisibleMessageCounters? = recorder.make()
        counters?.disappeared()
        XCTAssertTrue(recorder.shown.isEmpty)
        counters = nil
        XCTAssertTrue(recorder.ended.isEmpty)
    }

    func testAppearingInAWindowThatIsNotOnScreenStaysHidden() {
        let recorder = Recorder()
        let counters = recorder.make()
        let view = NSView()
        let window = offscreenWindow(containing: view)
        withExtendedLifetime(window) {
            counters.appeared(in: view)
            XCTAssertFalse(counters.isShown)
            XCTAssertTrue(recorder.shown.isEmpty)
        }
    }

    func testAWindowTheViewJoinsAfterAppearingIsFollowed() {
        let recorder = Recorder()
        let counters = recorder.make()
        let view = NSView()
        counters.appeared(in: view)
        XCTAssertEqual(recorder.shown.map { $0.1 }, [true])
        let window = offscreenWindow(containing: view)
        withExtendedLifetime(window) {
            counters.update(threads: [MessageCounterThread(peerId: userId, threadId: nil)])
            XCTAssertFalse(counters.isShown)
            XCTAssertEqual(recorder.shown.map { $0.1 }, [true, false])
        }
    }

    func testOneContextPerScreenEndedWhenTheScreenGoes() {
        let recorder = Recorder()
        var counters: VisibleMessageCounters? = recorder.make()
        let other = recorder.make()
        withExtendedLifetime(other) {
            counters?.update(threads: [MessageCounterThread(peerId: userId, threadId: nil)])
            counters?.updatePresence(isAppeared: true, isWindowVisible: true)
            other.update(threads: [MessageCounterThread(peerId: channelId, threadId: 7)])
            let id = recorder.threads[0].0
            let otherId = recorder.threads[1].0
            XCTAssertEqual(recorder.shown[0].0, id)
            XCTAssertNotEqual(otherId, id)
            counters = nil
            XCTAssertEqual(recorder.ended, [id])
        }
    }

    func testAScreenThatNeverReportedEndsNothing() {
        let recorder = Recorder()
        var counters: VisibleMessageCounters? = recorder.make()
        XCTAssertNotNil(counters)
        counters = nil
        XCTAssertTrue(recorder.ended.isEmpty)
    }
}
