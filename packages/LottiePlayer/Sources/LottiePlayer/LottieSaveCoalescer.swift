import Foundation

/// Decides when a dirty Lottie frame map may be rewritten. Pure value type: the caller passes the clock.
struct LottieSaveCoalescer {
    enum Action: Equatable {
        case saveNow
        case saveAfter(Double)
        case skip
    }

    static let interval: Double = 5.0

    private var lastSave: Double = -.infinity
    private var pending = false

    mutating func request(now: Double, force: Bool) -> Action {
        if force {
            return .saveNow
        }
        let elapsed = now - lastSave
        if elapsed >= Self.interval {
            return .saveNow
        }
        if pending {
            return .skip
        }
        pending = true
        return .saveAfter(max(0, Self.interval - elapsed))
    }

    mutating func didSave(now: Double) {
        lastSave = now
        pending = false
    }
}
