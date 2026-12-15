import Foundation
import TelegramCore

public func userPresenceStringRefreshTimeout(_ presence: TelegramUserPresence, timeDifference: Int32, relativeTo timestamp: Int32) -> Double {
    switch presence.status {
    case let .present(statusTimestamp):

        let statusTimestampInt: Int = Int(statusTimestamp)
        let statusTimestamp = Int32(min(statusTimestampInt, Int(INT32_MAX)))

        if statusTimestamp > INT32_MAX - 1 {
            return Double.infinity
        }
        if statusTimestamp >= timestamp {
            return max(1.0, Double(statusTimestamp - timestamp))
        } else {
            let difference = timestamp - statusTimestamp
            if difference < 30 {
                return Double((30 - difference) + 1)
            } else if difference < 60 * 60 {
                return Double(60 - difference % 60 + 1)
            } else {
                return Double.infinity
            }
        }
    case .recently:
        let activeUntil = Int32(clamping: Int64(presence.lastActivity) - Int64(timeDifference) + 30)
        if activeUntil >= timestamp {
            return Double(activeUntil - timestamp + 1)
        } else {
            return Double.infinity
        }

    case .none, .lastWeek, .lastMonth:
        return Double.infinity
    }
}

public enum PeerPresenceStatusRefreshMode {
    case statusText
    case onlineState
}

public func peerPresenceStatusRefreshTimeout(_ presence: TelegramUserPresence, timeDifference: Int32, relativeTo timestamp: Double, mode: PeerPresenceStatusRefreshMode) -> Double {
    guard timestamp.isFinite, abs(timestamp) < 1e15 else {
        return Double.infinity
    }
    func until(_ second: Int64) -> Double {
        return max(0.05, Double(second) - timestamp)
    }
    let now = Int64(timestamp)
    switch presence.status {
    case let .present(statusTimestamp):
        if statusTimestamp >= Int32.max {
            return Double.infinity
        }
        let adjusted = Int64(statusTimestamp) - Int64(timeDifference)
        if case .onlineState = mode {
            return adjusted >= now ? until(adjusted + 1) : Double.infinity
        }
        if adjusted > now {
            return until(adjusted)
        }
        let difference = now - adjusted
        if difference < 59 {
            return until(adjusted + 59)
        } else if difference < 60 * 60 {
            let next = difference < 120 ? 120 : (difference / 60 + 1) * 60
            return until(adjusted + next)
        } else {
            return Double.infinity
        }
    case .recently:
        let activeUntil = Int64(presence.lastActivity) - Int64(timeDifference) + 30
        if activeUntil >= now {
            return until(activeUntil + 1)
        } else {
            return Double.infinity
        }
    case .none, .lastWeek, .lastMonth:
        return Double.infinity
    }
}
