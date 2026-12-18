import Foundation

final class CallFrameSlot<Frame>: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Frame?

    func offer(_ frame: Frame) -> Bool {
        lock.lock()
        let previous = pending
        pending = frame
        lock.unlock()
        return previous == nil
    }

    func take() -> Frame? {
        lock.lock()
        let current = pending
        pending = nil
        lock.unlock()
        return current
    }
}
