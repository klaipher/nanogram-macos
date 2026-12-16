import Foundation

/// One queued slot-file refresh covers every request that arrives before it starts: the refresh rewrites all slot files from their
/// current contents, so a second queued rewrite would produce the same end state and only add more `F_FULLFSYNC` I/O.
/// (Rewriting is the point of the refresh: it keeps all slot file timestamps uniform, so unchanged files are not skipped.)
final class HiddenChatsRefreshCoalescer {
    private let lock = NSLock()
    private var queued = false

    /// True when the caller must enqueue a refresh; false when one is already waiting.
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if queued { return false }
        queued = true
        return true
    }

    /// Call when the queued refresh starts, before it reads anything, so a request that arrives meanwhile queues a new one.
    func begin() {
        lock.lock(); queued = false; lock.unlock()
    }
}
