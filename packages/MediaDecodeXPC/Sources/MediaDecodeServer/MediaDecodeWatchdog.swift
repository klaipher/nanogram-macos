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

    // Nanogram: the timer ticks only while a guarded call is running (suspended or not; upstream ticked every 10 ms
    // forever, which kept the idle service and its standby twin waking ~12 times a second). Expiry is polled every
    // 10 ms as before; the 5 ms leeway lets the system coalesce wakeups and delays a kill by at most 5 ms against an
    // 8 s limit (`MediaDecodeLimits.watchdog`), so the watchdog's purpose is unchanged.
    static let tickInterval: DispatchTimeInterval = .milliseconds(10)
    static let tickLeeway: DispatchTimeInterval = .milliseconds(5)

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

    /// Lock held. Arms the repeating timer while some non-expired guarded call exists, suspended or not (a suspended call must keep
    /// the timer: a decode that suspends and resumes around every input read would otherwise re-arm it each time and
    /// never reach a tick), and parks it when there is none.
    private func updateTimerLocked() {
        guard let timer else { return }
        let needed = active.values.contains { !$0.2 }
        guard needed != armed else { return }
        armed = needed
        if needed {
            timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval, leeway: Self.tickLeeway)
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
