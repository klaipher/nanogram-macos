import Foundation

final class ImageDecodeIdleExit {
    final class Activity {
        private let lock = NSLock()
        private var owner: ImageDecodeIdleExit?

        init(owner: ImageDecodeIdleExit) { self.owner = owner }

        deinit { finish() }

        func finish() {
            lock.lock()
            let owner = self.owner
            self.owner = nil
            lock.unlock()
            owner?.endRequest()
        }
    }

    private let lock = NSLock()
    private let timeout: TimeInterval
    private let clock: () -> TimeInterval
    private let terminate: () -> Void
    private var visible: Set<UUID> = []
    private var activeRequests = 0
    private var lastActivity: TimeInterval
    private var terminated = false
    private var timer: DispatchSourceTimer?
    private var armed = false

    // Nanogram: a one-shot deadline at lastActivity + timeout instead of upstream's 1 s repeating tick, parked while a
    // request runs or a visible consumer is registered (the service never exits then). Exit time is unchanged.
    var isArmed: Bool {
        lock.lock(); defer { lock.unlock() }
        return armed
    }

    init(timeout: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.timeout = timeout
        self.clock = clock
        self.terminate = terminate
        lastActivity = clock()
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer
        timer.resume()
        updateTimerLocked(reschedule: true)
    }

    /// Lock held. Arms the one-shot deadline while nothing keeps the service alive, parks it otherwise. Activity only
    /// moves `lastActivity`; the pending deadline then fires early, finds time left and reschedules in `check()`.
    private func updateTimerLocked(reschedule: Bool) {
        guard let timer else { return }
        let needed = !terminated && activeRequests == 0 && visible.isEmpty
        if needed {
            guard !armed || reschedule else { return }
            armed = true
            let remaining = max(0, lastActivity + timeout - clock())
            timer.schedule(deadline: .now() + remaining, leeway: .milliseconds(250))
        } else if armed {
            armed = false
            timer.schedule(deadline: .distantFuture)
        }
    }

    func activity() {
        lock.lock()
        lastActivity = clock()
        lock.unlock()
    }

    func setVisible(_ value: Bool, owner: UUID) {
        lock.lock()
        if value { visible.insert(owner) } else { visible.remove(owner) }
        lastActivity = clock()
        updateTimerLocked(reschedule: false)
        lock.unlock()
    }

    func beginRequest() -> Activity {
        lock.lock()
        activeRequests += 1
        lastActivity = clock()
        updateTimerLocked(reschedule: false)
        lock.unlock()
        return Activity(owner: self)
    }

    private func endRequest() {
        lock.lock()
        activeRequests -= 1
        lastActivity = clock()
        updateTimerLocked(reschedule: false)
        lock.unlock()
    }

    func check() {
        lock.lock()
        let shouldTerminate = !terminated && activeRequests == 0 && visible.isEmpty && clock() - lastActivity >= timeout
        if shouldTerminate { terminated = true }
        updateTimerLocked(reschedule: true)
        lock.unlock()
        if shouldTerminate { terminate() }
    }
}
