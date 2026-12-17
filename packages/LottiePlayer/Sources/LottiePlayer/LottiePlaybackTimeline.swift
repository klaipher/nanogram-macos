import Foundation

struct LottiePlaybackTimeline {
    enum Decision: Equatable {
        case hold
        case show(lag: Int)
    }

    static let maximumStride = 8

    private let frameDuration: Double
    private let maximumGap: Double
    private var anchor: Double?
    private var lastTick: Double = 0
    private var lastTarget: Int = 0
    private var pendingTarget: Int = 0
    private var reanchored = false
    private var recentSteps: [Int] = []
    private(set) var consumed: Int = 0
    private(set) var stride: Int = 1

    init(frameDuration: Double, maximumGap: Double = 0.5) {
        self.frameDuration = max(frameDuration, 0.001)
        self.maximumGap = maximumGap
    }

    mutating func evaluate(now: Double, headAdvance: Int, canSkip: Bool) -> Decision {
        self.reanchored = false
        guard let anchor = self.anchor else {
            return .show(lag: 0)
        }
        if now - self.lastTick > self.maximumGap {
            self.reanchor(now: now, ordinal: self.consumed + headAdvance)
            return .show(lag: 0)
        }
        let elapsed = (now - anchor) / self.frameDuration
        let target = Int((elapsed + 0.5).rounded(.down))
        self.pendingTarget = target
        let headOrdinal = self.consumed + max(1, headAdvance)
        if headOrdinal > target {
            return .hold
        }
        if target > headOrdinal {
            if canSkip {
                return .show(lag: target - headOrdinal)
            }
            self.reanchor(now: now, ordinal: headOrdinal)
        }
        return .show(lag: 0)
    }

    mutating func didShow(now: Double, advance: Int, skipped: Int) {
        if self.anchor == nil {
            self.anchor = now
            self.consumed = 0
            self.lastTick = now
            self.lastTarget = 0
            return
        }
        self.consumed += max(1, advance) + max(0, skipped)
        self.lastTick = now
        if self.reanchored {
            self.lastTarget = self.pendingTarget
            self.recentSteps.removeAll()
            self.stride = 1
            return
        }
        let observed = max(1, self.pendingTarget - self.lastTarget)
        self.lastTarget = self.pendingTarget
        self.recentSteps.append(min(observed, LottiePlaybackTimeline.maximumStride))
        if self.recentSteps.count > 4 {
            self.recentSteps.removeFirst()
        }
        self.stride = self.recentSteps.count == 4 ? max(1, self.recentSteps.min() ?? 1) : 1
    }

    private mutating func reanchor(now: Double, ordinal: Int) {
        self.anchor = now - Double(ordinal) * self.frameDuration
        self.pendingTarget = ordinal
        self.reanchored = true
    }
}

enum LottiePowerRate {
    static func divisor(lowPowerMode: Bool, thermalState: ProcessInfo.ThermalState) -> Int {
        if lowPowerMode {
            return 2
        }
        switch thermalState {
        case .serious, .critical:
            return 2
        default:
            return 1
        }
    }

    static var currentDivisor: Int {
        return LottiePowerRateMonitor.shared.divisor
    }
}

private final class LottiePowerRateMonitor: @unchecked Sendable {
    static let shared = LottiePowerRateMonitor()

    private let lock = NSLock()
    private var value: Int
    private var observers: [NSObjectProtocol] = []

    var divisor: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.value
    }

    private init() {
        self.value = LottiePowerRateMonitor.read()
        let refresh: (Notification) -> Void = { [weak self] _ in
            self?.refresh()
        }
        var names: [Notification.Name] = [ProcessInfo.thermalStateDidChangeNotification]
        if #available(macOS 12.0, *) {
            names.append(Notification.Name.NSProcessInfoPowerStateDidChange)
        }
        self.observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil, using: refresh)
        }
    }

    private static func read() -> Int {
        var lowPower = false
        if #available(macOS 12.0, *) {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        return LottiePowerRate.divisor(lowPowerMode: lowPower, thermalState: ProcessInfo.processInfo.thermalState)
    }

    private func refresh() {
        let updated = LottiePowerRateMonitor.read()
        self.lock.lock()
        self.value = updated
        self.lock.unlock()
    }
}
