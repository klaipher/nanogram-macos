import Foundation
import Darwin
import MediaDecodeTransport
import MediaDecodeXPC

final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog(limit: MediaDecodeLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let lock = NSLock()
    private let limit: TimeInterval
    private let clock: () -> TimeInterval
    private let terminate: () -> Void
    private var active: [UUID: (TimeInterval, UnsafeMutableRawPointer, Bool, TimeInterval?)] = [:]
    private var timer: DispatchSourceTimer?
    private var armed = false

    // Nanogram: one one-shot deadline instead of a repeating tick. The timer is armed only while a running (not suspended) guarded
    // call exists, at the earliest `start + limit` of those calls, and re-armed whenever the set changes (start, end, suspend,
    // resume). Upstream ticked every 10 ms forever (idle service and its standby twin woke ~12 times a second); the first fix
    // ticked every 10 ms while a call ran (a looping video or GIF in view kept 100 wakeups a second). Expiry semantics are
    // unchanged: a call is killed `limit` after it started, suspended time not counted; the 5 ms leeway delays a kill by at
    // most 5 ms against the 8 s limit (`MediaDecodeLimits.watchdog`).
    static let tickLeeway: DispatchTimeInterval = .milliseconds(5)

    private var scheduledDeadline: TimeInterval?

    var isArmed: Bool {
        lock.lock(); defer { lock.unlock() }
        return armed
    }

    init(limit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.limit = limit; self.clock = clock; self.terminate = terminate
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.MediaDecode.watchdog", qos: .userInteractive))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer; timer.resume()
        updateTimerLocked()
    }

    /// Earliest expiry among running, non-expired calls, in the clock's domain. Lock held.
    static func nextDeadline(_ calls: some Sequence<(start: TimeInterval, expired: Bool, suspended: Bool)>, limit: TimeInterval) -> TimeInterval? {
        var earliest: TimeInterval?
        for call in calls where !call.expired && !call.suspended {
            let deadline = call.start + limit
            if earliest.map({ deadline < $0 }) ?? true { earliest = deadline }
        }
        return earliest
    }

    /// Lock held. Re-arms the one-shot timer at the next deadline, or parks it when no running call is left. A suspended call has no
    /// deadline (its wait for input does not count); `resume` shifts its start by the suspended time and the deadline is computed again.
    private func updateTimerLocked() {
        guard let timer else { return }
        let deadline = Self.nextDeadline(active.values.map { (start: $0.0, expired: $0.2, suspended: $0.3 != nil) }, limit: limit)
        guard deadline != scheduledDeadline else { return }
        scheduledDeadline = deadline
        armed = deadline != nil
        if let deadline {
            let delay = max(0, deadline - clock())
            timer.schedule(deadline: .now() + .nanoseconds(Int(min(delay, 3600) * 1_000_000_000)), leeway: Self.tickLeeway)
        } else {
            timer.schedule(deadline: .distantFuture)
        }
    }

    func check() {
        lock.lock(); defer { lock.unlock() }
        var expired = false
        for (key, item) in active where !item.2 && item.3 == nil && clock() - item.0 >= limit {
            MDAtomicStore32(item.1, 3)
            active[key]?.2 = true
            expired = true
        }
        scheduledDeadline = nil  // the one-shot has fired: always re-arm from the current state
        updateTimerLocked()
        if expired { terminate() }
    }

    func suspend(marker: UnsafeMutableRawPointer) {
        lock.lock(); defer { lock.unlock() }
        for key in active.keys where active[key]?.1 == marker && active[key]?.3 == nil {
            active[key]?.3 = clock()
        }
        updateTimerLocked()
        if MDAtomicLoad32(marker) == 1 { MDAtomicStore32(marker, 0) }
    }

    func resume(marker: UnsafeMutableRawPointer) {
        lock.lock(); defer { lock.unlock() }
        for key in active.keys where active[key]?.1 == marker {
            if let suspended = active[key]?.3 {
                active[key]?.0 += clock() - suspended
                active[key]?.3 = nil
            }
        }
        updateTimerLocked()
        if MDAtomicLoad32(marker) == 0 { MDAtomicStore32(marker, 1) }
    }

    func guarded<T>(marker: UnsafeMutableRawPointer, _ body: () -> T) -> T {
        let token = UUID()
        lock.lock()
        active[token] = (clock(), marker, false, nil)
        MDAtomicStore32(marker, 1)
        updateTimerLocked()
        lock.unlock()
        let previous = MDCrashEnter(marker)
        defer {
            MDCrashLeave(previous)
            lock.lock()
            if let item = active.removeValue(forKey: token), !item.2, clock() - item.0 >= limit {
                MDAtomicStore32(marker, 3); terminate()
            }
            if MDAtomicLoad32(marker) == 1 { MDAtomicStore32(marker, 0) }
            updateTimerLocked()
            lock.unlock()
        }
        return body()
    }
}
