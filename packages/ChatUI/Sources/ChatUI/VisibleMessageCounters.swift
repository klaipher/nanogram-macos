import AppKit
import Postbox
import TelegramCore
import TelegramContext
import NanogramRuntime

public struct MessageCounterThread: Equatable {
    public let peerId: PeerId
    public let threadId: Int64?

    public init(peerId: PeerId, threadId: Int64?) {
        self.peerId = peerId
        self.threadId = threadId
    }
}

func chatMessageCounterThreads(location: ChatLocation, hidesCounters: Bool) -> [MessageCounterThread] {
    if hidesCounters {
        return []
    }
    switch location {
    case let .peer(peerId):
        return [MessageCounterThread(peerId: peerId, threadId: nil)]
    case let .thread(message):
        if message.isForumPost {
            return [MessageCounterThread(peerId: message.peerId, threadId: message.threadId)]
        }
        return []
    }
}

public final class VisibleMessageCounters {
    private let updateThreads: (Int, [MessageCounterThread]) -> Void
    private let updateShown: (Int, Bool) -> Void
    private let end: (Int) -> Void

    private var threads: [MessageCounterThread]?
    private var isAppeared = false
    private weak var view: NSView?
    private(set) var isShown = false
    private var didReport = false

    private lazy var windowObserver = WindowVisibilityObserver(onChange: { [weak self] visible in
        guard let self else {
            return
        }
        self.updatePresence(isAppeared: self.isAppeared, isWindowVisible: visible)
    })

    private var id: Int {
        return ObjectIdentifier(self).hashValue
    }

    init(updateThreads: @escaping (Int, [MessageCounterThread]) -> Void, updateShown: @escaping (Int, Bool) -> Void, end: @escaping (Int) -> Void) {
        self.updateThreads = updateThreads
        self.updateShown = updateShown
        self.end = end
    }

    public convenience init(viewTracker: AccountViewTracker) {
        self.init(updateThreads: { [weak viewTracker] id, threads in
            viewTracker?.updateVisibleMessageCounters(context: id, threads: threads.map { (peerId: $0.peerId, threadId: $0.threadId) })
        }, updateShown: { [weak viewTracker] id, isShown in
            viewTracker?.updateMessageCounterContextShown(context: id, isShown: isShown)
        }, end: { [weak viewTracker] id in
            viewTracker?.endMessageCounterContext(context: id)
        })
    }

    deinit {
        if self.didReport {
            self.end(self.id)
        }
    }

    public func update(threads: [MessageCounterThread]) {
        self.followViewWindow()
        if self.threads == threads {
            return
        }
        self.threads = threads
        self.didReport = true
        self.updateThreads(self.id, threads)
    }

    public func appeared(in view: NSView) {
        self.isAppeared = true
        self.view = view
        self.windowObserver.window = view.window
        self.updatePresence(isAppeared: true, isWindowVisible: self.windowObserver.isVisible)
    }

    public func disappeared() {
        self.updatePresence(isAppeared: false, isWindowVisible: false)
    }

    private func followViewWindow() {
        guard self.isAppeared, let window = self.view?.window, window !== self.windowObserver.window else {
            return
        }
        self.windowObserver.window = window
        self.updatePresence(isAppeared: true, isWindowVisible: self.windowObserver.isVisible)
    }

    func updatePresence(isAppeared: Bool, isWindowVisible: Bool) {
        self.isAppeared = isAppeared
        let isShown = isAppeared && isWindowVisible
        if isShown == self.isShown {
            return
        }
        self.isShown = isShown
        self.didReport = true
        self.updateShown(self.id, isShown)
    }
}
