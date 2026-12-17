import Foundation
import Darwin

final class LottieFrameBufferPool: @unchecked Sendable {
    static let baseByteLimit = 4 * 1024 * 1024
    static let ceilingByteLimit = 48 * 1024 * 1024
    static let shared = LottieFrameBufferPool(byteLimit: LottieFrameBufferPool.baseByteLimit, ceilingByteLimit: LottieFrameBufferPool.ceilingByteLimit, idleTrim: 0.5)

    private let lock = NSLock()
    private var buffers: [Int: [UnsafeMutableRawPointer]] = [:]
    private var pooledBytes = 0
    private var lastReturn: CFAbsoluteTime = 0
    private var trimScheduled = false
    private let baseByteLimit: Int
    private let ceilingByteLimit: Int
    private var reservedBytes = 0
    private let idleTrim: Double

    init(byteLimit: Int, ceilingByteLimit: Int? = nil, idleTrim: Double) {
        self.baseByteLimit = byteLimit
        self.ceilingByteLimit = max(byteLimit, ceilingByteLimit ?? byteLimit)
        self.idleTrim = idleTrim
    }

    deinit {
        self.trim()
    }

    private var byteLimit: Int {
        return min(self.ceilingByteLimit, max(self.baseByteLimit, self.reservedBytes))
    }

    var currentByteLimit: Int {
        lock.lock()
        defer { lock.unlock() }
        return byteLimit
    }

    func reserve(_ bytes: Int) {
        guard bytes > 0 else {
            return
        }
        lock.lock()
        reservedBytes += bytes
        lock.unlock()
    }

    func releaseReservation(_ bytes: Int) {
        guard bytes > 0 else {
            return
        }
        lock.lock()
        reservedBytes = max(0, reservedBytes - bytes)
        guard pooledBytes > byteLimit else {
            lock.unlock()
            return
        }
        let released = buffers.keys.sorted(by: >).map { length in
            let list = buffers[length] ?? []
            let excess = max(0, pooledBytes - byteLimit)
            let count = min(list.count, excess / length + (excess % length == 0 ? 0 : 1))
            if count > 0 {
                buffers[length] = count == list.count ? nil : Array(list.dropLast(count))
                pooledBytes -= count * length
            }
            return list.suffix(count)
        }
        lock.unlock()
        for list in released {
            for buffer in list { free(buffer) }
        }
    }

    static func reservation(forFrameBytes bytes: Int) -> Int {
        return max(0, bytes) * 2
    }

    static func length(_ size: Int) -> Int {
        return max(size, 1)
    }

    var pooled: Int {
        lock.lock()
        defer { lock.unlock() }
        return pooledBytes
    }

    func take(_ size: Int) -> UnsafeMutableRawPointer? {
        let length = Self.length(size)
        lock.lock()
        if let buffer = buffers[length]?.popLast() {
            pooledBytes -= length
            lock.unlock()
            return buffer
        }
        lock.unlock()
        return malloc(length)
    }

    func give(_ buffer: UnsafeMutableRawPointer, size: Int) {
        let length = Self.length(size)
        lock.lock()
        guard pooledBytes + length <= byteLimit else {
            lock.unlock()
            free(buffer)
            return
        }
        buffers[length, default: []].append(buffer)
        pooledBytes += length
        lastReturn = CFAbsoluteTimeGetCurrent()
        let schedule = !trimScheduled
        trimScheduled = true
        lock.unlock()
        if schedule { scheduleTrim(after: idleTrim) }
    }

    func trim() {
        lock.lock()
        let released = buffers
        buffers = [:]
        pooledBytes = 0
        lock.unlock()
        for (_, list) in released {
            for buffer in list { free(buffer) }
        }
    }

    private func scheduleTrim(after delay: Double) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.trimIfIdle()
        }
    }

    private func trimIfIdle() {
        lock.lock()
        let idle = CFAbsoluteTimeGetCurrent() - lastReturn
        guard idle >= idleTrim else {
            lock.unlock()
            scheduleTrim(after: idleTrim - idle)
            return
        }
        trimScheduled = false
        lock.unlock()
        trim()
    }

    func data(wrapping buffer: UnsafeMutableRawPointer, count: Int) -> Data {
        return Data(bytesNoCopy: buffer, count: count, deallocator: .custom { pointer, count in
            self.give(pointer, size: count)
        })
    }
}

/// An animation's lazy claim on the pool's byte limit. Players whose frames go straight into IOSurfaces never touch
/// the pool, so the share is taken on the first pooled-buffer use (a CGImage made from a surface, a surface
/// that could not be leased, a content filter turned on after the player started, the cache's decode buffers) and
/// not when the player starts. `release` (player finish, stop, dispose) gives it back; a later pooled use takes it
/// again, so a frame shown after the player ended costs at most that one share until the animation goes away.
final class LottieFrameClaim {
    private let pool: LottieFrameBufferPool
    private let frameBytes: Int
    private let lock = NSLock()
    private var reservation: LottieFrameReservation?

    init(pool: LottieFrameBufferPool, frameBytes: Int) {
        self.pool = pool
        self.frameBytes = frameBytes
    }

    var isHeld: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.reservation != nil
    }

    func acquire() {
        self.lock.lock()
        if self.reservation == nil {
            self.reservation = LottieFrameReservation(pool: self.pool, frameBytes: self.frameBytes)
        }
        self.lock.unlock()
    }

    func release() {
        self.lock.lock()
        let held = self.reservation
        self.reservation = nil
        self.lock.unlock()
        held?.release()
    }
}

/// A player's claim on the pool's byte limit. Held only while the player can produce pooled frames: it is released
/// exactly once, on finish, stop or deinit, whichever comes first.
final class LottieFrameReservation {
    private let pool: LottieFrameBufferPool
    private let bytes: Int
    private let lock = NSLock()
    private var held = true

    init(pool: LottieFrameBufferPool, frameBytes: Int) {
        self.pool = pool
        self.bytes = LottieFrameBufferPool.reservation(forFrameBytes: frameBytes)
        pool.reserve(self.bytes)
    }

    func release() {
        self.lock.lock()
        let wasHeld = self.held
        self.held = false
        self.lock.unlock()
        if wasHeld {
            self.pool.releaseReservation(self.bytes)
        }
    }

    deinit {
        self.release()
    }
}
