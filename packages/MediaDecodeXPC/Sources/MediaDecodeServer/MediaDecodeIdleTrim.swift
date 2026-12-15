import Foundation
import Darwin

/// Nanogram: gives the decode service's memory back when nobody uses it. The service kept 82 MiB for the whole 91 s the app was hidden
/// (the last session had closed, the working set stayed). When the last connection closes, one one-shot deadline trims the malloc
/// zones (`trimAfter`) and a later one exits the process (`exitAfter`); launchd starts it again on the next connection. A new connection
/// cancels both. No repeating timer: nothing runs while the service is busy, and nothing runs after it has exited.
final class MediaDecodeIdleTrim {
    typealias Schedule = (TimeInterval, @escaping () -> Void) -> DispatchWorkItem

    static let defaultTrimAfter: TimeInterval = 5
    static let defaultExitAfter: TimeInterval = 45

    private let lock = NSLock()
    private let trimAfter: TimeInterval
    private let exitAfter: TimeInterval
    private let schedule: Schedule
    private let trim: () -> Void
    private let terminate: () -> Void
    private var connections = 0
    private var generation = 0
    private var pending: [DispatchWorkItem] = []

    init(trimAfter: TimeInterval = defaultTrimAfter, exitAfter: TimeInterval = defaultExitAfter,
         schedule: @escaping Schedule = { delay, work in
             let item = DispatchWorkItem(block: work)
             DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: item)
             return item
         },
         trim: @escaping () -> Void = { _ = malloc_zone_pressure_relief(nil, 0) },
         terminate: @escaping () -> Void = { exit(EXIT_SUCCESS) }) {
        self.trimAfter = trimAfter; self.exitAfter = exitAfter
        self.schedule = schedule; self.trim = trim; self.terminate = terminate
    }

    func connectionOpened() {
        lock.lock()
        connections += 1
        cancelLocked()
        lock.unlock()
    }

    func connectionClosed() {
        lock.lock()
        connections = max(0, connections - 1)
        guard connections == 0 else { lock.unlock(); return }
        cancelLocked()
        let token = generation
        let trimItem = schedule(trimAfter) { [weak self] in
            guard let self, self.isIdle(token) else { return }
            self.trim()
        }
        let exitItem = schedule(exitAfter) { [weak self] in
            guard let self, self.isIdle(token) else { return }
            self.terminate()
        }
        pending = [trimItem, exitItem]
        lock.unlock()
    }

    private func isIdle(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return connections == 0 && generation == token
    }

    private func cancelLocked() {
        generation += 1
        pending.forEach { $0.cancel() }
        pending.removeAll()
    }
}
