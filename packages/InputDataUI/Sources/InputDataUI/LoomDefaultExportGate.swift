import Foundation

final class LoomDefaultExportGate: @unchecked Sendable {
    static let shared = LoomDefaultExportGate()

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var exported = Set<String>()

    init(queue: DispatchQueue = DispatchQueue(label: "loom.screen.export-default", qos: .utility)) {
        self.queue = queue
    }

    @discardableResult
    func exportOnce(id: String, _ work: @escaping @Sendable () -> Void) -> Bool {
        lock.lock()
        let first = exported.insert(id).inserted
        lock.unlock()
        guard first else { return false }
        queue.async(execute: work)
        return true
    }

    /// Returns once every export queued so far has run (tests read the exported file right after embedding a screen).
    func waitUntilIdle() {
        queue.sync {}
    }
}
