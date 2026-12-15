import Foundation
import Darwin

/// Nanogram: gives the decode service's freed malloc memory back when no stream is open. The app keeps its decode connections for life
/// (prewarm and standby pings), so the trigger is the stream count across all sessions, not connections: when it drops to 0, one
/// one-shot deadline (`trimAfter`) runs `malloc_zone_pressure_relief` once. A new stream cancels it; the next idle period arms it again.
/// No repeating timer: nothing runs while streams are open, and nothing runs after the trim until streams have come and gone again.
/// The process is never exited from here.
final class MediaDecodeIdleTrim {
    typealias Schedule = (TimeInterval, @escaping () -> Void) -> DispatchWorkItem

    static let defaultTrimAfter: TimeInterval = 5
    static let shared = MediaDecodeIdleTrim()

    private let lock = NSLock()
    private let trimAfter: TimeInterval
    private let schedule: Schedule
    private let trim: () -> Void
    private var generation = 0
    private var pending: DispatchWorkItem?

    init(trimAfter: TimeInterval = defaultTrimAfter,
         schedule: @escaping Schedule = { delay, work in
             let item = DispatchWorkItem(block: work)
             DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: item)
             return item
         },
         trim: @escaping () -> Void = { _ = malloc_zone_pressure_relief(nil, 0) }) {
        self.trimAfter = trimAfter
        self.schedule = schedule
        self.trim = trim
    }

    /// Called with the number of open streams after every open and destroy.
    func streamCountChanged(_ count: Int) {
        lock.lock(); defer { lock.unlock() }
        generation += 1
        pending?.cancel()
        pending = nil
        guard count == 0 else { return }
        let token = generation
        pending = schedule(trimAfter) { [weak self] in
            guard let self, self.claim(token) else { return }
            self.trim()
        }
    }

    /// True once per idle period: the deadline is still current (no stream opened or closed since).
    private func claim(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard generation == token else { return false }
        generation += 1
        pending = nil
        return true
    }
}
