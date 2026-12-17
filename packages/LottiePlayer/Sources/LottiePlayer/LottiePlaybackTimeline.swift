import Foundation
import LoomNative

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

/// Lottie's side of the power policy. `DisplayLinkPowerPolicy` (LoomNative) is the single place that decides the system
/// asks for less work; the shared display link does not slow content clocks (`isContent`), so the only halving of a Lottie tick
/// happens here, and only for players that can skip frames (they keep exact speed by showing every other content
/// frame). Players with sound, triggers, once/onceEnd/loopAt policies or no cached frames tick at full rate.
enum LottiePowerRate {
    static func tickDuration(frameDuration: Double, canSkip: Bool, systemReducesRate: Bool) -> Double {
        return canSkip && systemReducesRate ? frameDuration * 2 : frameDuration
    }

    static var systemReducesRate: Bool {
        return LottiePowerState.shared.reducesRate
    }
}

private final class LottiePowerState: @unchecked Sendable {
    static let shared = LottiePowerState()

    private let lock = NSLock()
    private var value: Bool = false
    private var observation: DisplayLinkPowerObservation?

    var reducesRate: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.value
    }

    private init() {
        let observation = DisplayLinkPowerPolicy.observe { [weak self] reduced in
            guard let self else {
                return
            }
            self.lock.lock()
            self.value = reduced
            self.lock.unlock()
        }
        self.value = observation.initialValue
        self.observation = observation
    }
}

enum LottieFrameStepping {
    /// The producer works on every `step`-th content frame (content faster than the render rate). The next input is
    /// rounded up to a multiple of `step`, so content steps stay `step` (times the skip stride) instead of drifting.
    static func aligned(_ frame: Int32, step: Int32) -> Int32 {
        let step = max(1, step)
        let remainder = frame % step
        return remainder == 0 ? frame : frame + (step - remainder)
    }
}
