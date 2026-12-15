import Cocoa

final class BuiltinBackgroundStore: @unchecked Sendable {
    private final class Weak {
        weak var image: NSImage?

        init(_ image: NSImage) {
            self.image = image
        }
    }

    private let lock = NSLock()
    private let renderLocks: [Bool: NSLock] = [false: NSLock(), true: NSLock()]
    private var cache: [Bool: Weak] = [:]
    private var held: [Bool: NSImage] = [:]
    private var released = Set<Bool>()

    func cached(isDark: Bool) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let image = cache[isDark]?.image else {
            return nil
        }
        held[isDark] = image
        released.remove(isDark)
        return image
    }

    func image(isDark: Bool, render: () -> NSImage?) -> NSImage? {
        if let image = cached(isDark: isDark) {
            return image
        }
        let renderLock = renderLocks[isDark] ?? NSLock()
        renderLock.lock()
        defer { renderLock.unlock() }
        if let image = cached(isDark: isDark) {
            return image
        }
        guard let image = render() else {
            return nil
        }
        lock.lock()
        cache[isDark] = Weak(image)
        held[isDark] = image
        released.remove(isDark)
        lock.unlock()
        return image
    }

    func releaseHeld() {
        lock.lock()
        let keys = held.keys
        released.formUnion(keys)
        let dropped = held
        held.removeAll()
        lock.unlock()
        _ = dropped
    }

    func takeReleased(isDark: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasReleased = released.contains(isDark)
        released.removeAll()
        return wasReleased
    }

    func needsRender(isDark: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cache[isDark]?.image == nil
    }
}
