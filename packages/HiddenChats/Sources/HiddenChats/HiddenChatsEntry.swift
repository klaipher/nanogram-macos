import AppKit
import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit

public final class HiddenChatsEntry {
    public static let shared = HiddenChatsEntry()

    public var backend: HiddenChatsSpaceBackend?
    public var enter: ((Account, any HiddenChatsSpaceSlot, NSView) -> Void)?
    public var addChats: ((Account) -> Void)?
    public var deleteCurrentSpace: ((Account) -> Void)?

    private struct EnterTarget {
        let query: String
        weak var account: Account?
        weak var origin: NSView?
    }

    private var store: (any HiddenChatsSpaceStore)?
    private var gate: (any HiddenChatsSpaceGate)?
    private let prepareQueue = DispatchQueue(label: "HiddenChatsEntry.prepare", qos: .utility)
    private let clearedQuery = ValuePromise<String?>(nil, ignoreRepeated: true)
    private var submittedQuery: String?
    private var enterTarget: EnterTarget?
    private let occupiedSlotsValue = Atomic<Set<Int>>(value: [])
    private var slotFileNames: Set<String> = []
    private var slotsReady = false
    private let occupancyDisposable = MetaDisposable()

    private init() {
    }

    func slotChangedError() -> Error {
        return self.backend?.slotChangedError() ?? HiddenChatsSpaceError.slotChanged
    }

    public func configure(directory: URL) {
        guard let backend = self.backend else {
            return
        }
        let store = backend.makeStore(directory)
        self.store = store
        self.gate = backend.makeGate(store)
        let queue = self.prepareQueue
        self.prepareQueue.async {
            try? store.prepare()
        }
        guard let accountManager = HiddenChatsStorage.accountManager else {
            return
        }
        let occupiedSlotsValue = self.occupiedSlotsValue
        self.occupancyDisposable.set(HiddenChatsStorage.occupiedSlots(accountManager: accountManager).start(next: { slots in
            _ = occupiedSlotsValue.swap(slots)
        }))
        self.prepareQueue.async { [weak self] in
            if store.usesUniformSlots {
                self?.markSlotsReady(store: store)
                return
            }
            guard let legacy = try? store.legacyOccupiedSlots() else {
                return
            }
            _ = (HiddenChatsStorage.updateOccupiedSlots(accountManager: accountManager, { $0.union(legacy) }) |> deliverOn(Queue(queue: queue))).start(completed: { [weak self] in
                guard (try? store.adoptUniformSlots()) != nil else {
                    return
                }
                self?.markSlotsReady(store: store)
            })
        }
    }

    /// The launch-time uniform rewrite keeps every slot's file times together (no slot stands out as the one in use),
    /// but it costs about 150-170 ms of F_FULLFSYNC writes. When the times are already uniform it runs once launch has
    /// settled; when they are not (a crash between a write and its refresh), it runs right away. Every write during use
    /// still refreshes all slots through refreshSlotFiles() right away, so the times stay uniform.
    static let launchRefreshDelay: Double = 20.0

    /// 0 when the slot file times are uneven and must be repaired now, `launchRefreshDelay` otherwise.
    static func launchRefreshDelay(forModificationTimes times: [TimeInterval]) -> Double {
        return HiddenChatsSlotTimes.isUniform(times) ? launchRefreshDelay : 0
    }

    private func markSlotsReady(store: any HiddenChatsSpaceStore) {
        self.slotsReady = true
        try? store.ensureSlotFiles(names: Array(self.slotFileNames).sorted())
        let delay = HiddenChatsEntry.launchRefreshDelay(forModificationTimes: store.slotFileModificationTimes())
        if delay <= 0 {
            self.refreshSlotFiles()
            return
        }
        self.prepareQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.refreshSlotFiles()
        }
    }

    public var occupiedSlots: Set<Int> {
        return self.occupiedSlotsValue.with { $0 }
    }

    public func registerSlotFiles(_ names: [String]) {
        self.prepareQueue.async { [weak self] in
            guard let self = self else {
                return
            }
            let added = Set(names).subtracting(self.slotFileNames)
            guard !added.isEmpty else {
                return
            }
            self.slotFileNames.formUnion(added)
            if self.slotsReady, let store = self.store {
                try? store.ensureSlotFiles(names: Array(self.slotFileNames).sorted())
                try? store.refreshSlotFiles()
            }
        }
    }

    public func setSlot(_ index: Int, occupied: Bool) {
        _ = self.occupiedSlotsValue.modify { slots in
            var slots = slots
            if occupied {
                slots.insert(index)
            } else {
                slots.remove(index)
            }
            return slots
        }
        if let accountManager = HiddenChatsStorage.accountManager {
            _ = HiddenChatsStorage.updateOccupiedSlots(accountManager: accountManager, { slots in
                var slots = slots
                if occupied {
                    slots.insert(index)
                } else {
                    slots.remove(index)
                }
                return slots
            }).start()
        }
        self.refreshSlotFiles()
    }

    private let refreshCoalescer = HiddenChatsRefreshCoalescer()

    public func refreshSlotFiles() {
        guard self.refreshCoalescer.claim() else {
            return
        }
        self.prepareQueue.async { [weak self] in
            self?.refreshCoalescer.begin()
            guard let self = self, self.slotsReady, let store = self.store else {
                return
            }
            try? store.ensureSlotFiles(names: Array(self.slotFileNames).sorted())
            try? store.refreshSlotFiles()
        }
    }

    public var spaceStore: (any HiddenChatsSpaceStore)? {
        return self.store
    }

    public func evaluate(query: String, account: Account, origin: NSView) {
        assert(Thread.isMainThread)
        guard self.gate != nil, let normalized = self.backend?.normalizePhrase(query) else {
            self.cancel()
            return
        }
        self.enterTarget = EnterTarget(query: normalized, account: account, origin: origin)
        self.submit(normalized)
    }

    public func cleared(for query: String) -> Signal<Void, NoError> {
        guard self.gate != nil, let normalized = self.backend?.normalizePhrase(query) else {
            return .single(Void())
        }
        return Signal { [weak self] subscriber in
            let isActive = Atomic<Bool>(value: true)
            Queue.mainQueue().async {
                if isActive.with({ $0 }) {
                    self?.submit(normalized)
                }
            }
            guard let self = self else {
                subscriber.putNext(Void())
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let disposable = (self.clearedQuery.get() |> filter { $0 == normalized } |> take(1)).start(next: { _ in
                subscriber.putNext(Void())
                subscriber.putCompletion()
            })
            return ActionDisposable {
                _ = isActive.swap(false)
                disposable.dispose()
            }
        }
    }

    public func cancel() {
        assert(Thread.isMainThread)
        self.enterTarget = nil
        self.submittedQuery = nil
        self.gate?.cancel()
    }

    private func submit(_ normalized: String) {
        guard let gate = self.gate, let store = self.store, self.submittedQuery != normalized else {
            return
        }
        if !FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("header").path) {
            self.clearedQuery.set(normalized)
            return
        }
        self.submittedQuery = normalized
        self.clearedQuery.set(nil)
        gate.evaluate(normalized) { [weak self] outcome in
            guard let self = self else {
                return
            }
            if self.submittedQuery == normalized {
                self.submittedQuery = nil
            }
            switch outcome {
            case let .matched(slot):
                if let target = self.enterTarget, target.query == normalized, let account = target.account, let origin = target.origin {
                    self.enterTarget = nil
                    self.enter?(account, slot, origin)
                }
            case .notMatched:
                self.clearedQuery.set(normalized)
            case .superseded:
                break
            }
        }
    }
}
