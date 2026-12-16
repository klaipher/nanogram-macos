import Foundation

/// Thread-safe memo of a value that is expensive to compute and constant once it exists.
/// A nil result is not stored, so the next call computes again.
final class ApiMemoizedValue<Value> {
    private let lock = NSLock()
    private var stored: Value?

    func value(compute: () -> Value?) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        if let stored {
            return stored
        }
        let computed = compute()
        stored = computed
        return computed
    }
}
