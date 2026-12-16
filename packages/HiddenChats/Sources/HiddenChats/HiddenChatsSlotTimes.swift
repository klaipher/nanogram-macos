import Foundation

enum HiddenChatsSlotTimes {
    /// A refresh rewrites every slot file within a fraction of a second, so healthy times sit within seconds of each other.
    /// A write that crashed before its refresh leaves one file hours newer than the rest.
    static let tolerance: TimeInterval = 5

    static func isUniform(_ times: [TimeInterval], tolerance: TimeInterval = HiddenChatsSlotTimes.tolerance) -> Bool {
        guard let first = times.first else { return true }
        var low = first, high = first
        for time in times { low = min(low, time); high = max(high, time) }
        return high - low <= tolerance
    }
}
