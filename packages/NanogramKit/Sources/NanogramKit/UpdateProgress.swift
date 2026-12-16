import Foundation

public enum UpdateProgress {
    /// The whole percent of a download, 0 while the total is unknown (Sparkle reports the start of a download before
    /// its length), clamped to 0...100. Never divides by zero: `Int(.nan)` traps.
    public static func percent(current: Int, total: Int) -> Int {
        guard total > 0 else {
            return 0
        }
        let fraction = min(max(Double(current) / Double(total), 0), 1)
        return Int(fraction * 100)
    }

    public static func percentText(current: Int, total: Int) -> String {
        guard total > 0 else {
            return ""
        }
        return "\(percent(current: current, total: total))%"
    }
}
