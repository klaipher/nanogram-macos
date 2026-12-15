import Foundation
import Darwin
import CodeHighlightXPC

final class CodeHighlightWatchdog {
    static let shared = CodeHighlightWatchdog(limit: CodeHighlightLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let limit: TimeInterval
    private let terminate: () -> Void
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var active: [UUID: (started: TimeInterval, marker: UnsafeMutablePointer<UInt32>?, expired: Bool)] = [:]
    private var timer: DispatchSourceTimer?
    private var armed = false

    // Nanogram: the timer ticks only while a request is guarded (upstream ticked every 5 ms forever, even idle).
    // Interval and 1 ms leeway are unchanged, so expiry against the 0.75 s limit is detected as before.
    static let tickInterval: DispatchTimeInterval = .milliseconds(5)
    static let tickLeeway: DispatchTimeInterval = .milliseconds(1)

    var isArmed: Bool {
        lock.lock(); defer { lock.unlock() }
        return armed
    }

    init(limit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.limit = limit
        self.clock = clock
        self.terminate = terminate
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.CodeHighlight.watchdog", qos: .userInteractive))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer
        timer.resume()
        updateTimerLocked()
    }

    /// Lock held. Arms the repeating timer while a request that has not expired is guarded, parks it otherwise.
    private func updateTimerLocked() {
        guard let timer else { return }
        let needed = active.values.contains { !$0.expired }
        guard needed != armed else { return }
        armed = needed
        if needed {
            timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval, leeway: Self.tickLeeway)
        } else {
            timer.schedule(deadline: .distantFuture)
        }
    }

    func check() {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        let overdue = active.filter { !$0.value.expired && now - $0.value.started >= limit }
        for (id, entry) in overdue {
            entry.marker?.pointee = CodeHighlightLimits.boardSlotCulprit
            active[id]?.expired = true
        }
        updateTimerLocked()
        if !overdue.isEmpty { terminate() }
    }

    func guarded<T>(marker: UnsafeMutablePointer<UInt32>?, _ body: () -> T) -> T {
        let id = UUID()
        lock.lock()
        active[id] = (clock(), marker, false)
        marker?.pointee = CodeHighlightLimits.boardSlotBusy
        updateTimerLocked()
        lock.unlock()
        let previous = CodeHighlightCrashMarker.enter(marker)
        defer {
            CodeHighlightCrashMarker.leave(previous)
            lock.lock()
            if let entry = active[id], !entry.expired, clock() - entry.started >= limit {
                marker?.pointee = CodeHighlightLimits.boardSlotCulprit
                terminate()
            }
            active.removeValue(forKey: id)
            if marker?.pointee == CodeHighlightLimits.boardSlotBusy { marker?.pointee = CodeHighlightLimits.boardSlotIdle }
            updateTimerLocked()
            lock.unlock()
        }
        return body()
    }
}

enum CodeHighlightCrashMarker {
    static let fatalSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS]
    static let alternateStackSize = 128 * 1024

    static let markerKey: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()

    static let stackKey: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, { stack in
            var disabled = stack_t()
            disabled.ss_flags = SS_DISABLE
            sigaltstack(&disabled, nil)
            free(stack)
        })
        return key
    }()

    private(set) static var installed = false

    static func install() {
        _ = markerKey
        _ = stackKey
        installed = true
        let handler: @convention(c) (Int32) -> Void = { signal in
            CodeHighlightCrashMarker.markCurrentAsCulprit()
            Darwin.signal(signal, SIG_DFL)
            raise(signal)
        }
        for signal in fatalSignals {
            var action = sigaction()
            action.__sigaction_u = __sigaction_u(__sa_handler: handler)
            action.sa_flags = SA_ONSTACK
            sigemptyset(&action.sa_mask)
            sigaction(signal, &action, nil)
        }
    }

    static func markCurrentAsCulprit() {
        if let address = pthread_getspecific(markerKey) {
            address.assumingMemoryBound(to: UInt32.self).pointee = UInt32(2)
        }
    }

    static func enter(_ address: UnsafeMutablePointer<UInt32>?) -> UnsafeMutableRawPointer? {
        let previous = pthread_getspecific(markerKey)
        pthread_setspecific(markerKey, address.map { UnsafeMutableRawPointer($0) })
        if installed, address != nil, pthread_getspecific(stackKey) == nil, let stack = malloc(alternateStackSize) {
            var alternate = stack_t(ss_sp: stack, ss_size: alternateStackSize, ss_flags: 0)
            if sigaltstack(&alternate, nil) == 0 {
                pthread_setspecific(stackKey, stack)
            } else {
                free(stack)
            }
        }
        return previous
    }

    static func leave(_ previous: UnsafeMutableRawPointer?) {
        pthread_setspecific(markerKey, previous)
    }
}
