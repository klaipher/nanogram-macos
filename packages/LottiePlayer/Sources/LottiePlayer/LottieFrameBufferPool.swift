import Foundation
import Darwin

final class LottieFrameBufferPool {
    static let baseByteLimit = 4 * 1024 * 1024
    static let ceilingByteLimit = 48 * 1024 * 1024
    static let shared = LottieFrameBufferPool(byteLimit: LottieFrameBufferPool.baseByteLimit, ceilingByteLimit: LottieFrameBufferPool.ceilingByteLimit, idleTrim: 0.5)

    private var lock = os_unfair_lock()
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

    private var byteLimit: Int {
        return min(self.ceilingByteLimit, max(self.baseByteLimit, self.reservedBytes))
    }

    var currentByteLimit: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return byteLimit
    }

    func reserve(_ bytes: Int) {
        guard bytes > 0 else {
            return
        }
        os_unfair_lock_lock(&lock)
        reservedBytes += bytes
        os_unfair_lock_unlock(&lock)
    }

    func releaseReservation(_ bytes: Int) {
        guard bytes > 0 else {
            return
        }
        os_unfair_lock_lock(&lock)
        reservedBytes = max(0, reservedBytes - bytes)
        var excess: [UnsafeMutableRawPointer] = []
        while pooledBytes > byteLimit, let length = buffers.filter({ !$0.value.isEmpty }).keys.max(), var list = buffers[length], let buffer = list.popLast() {
            buffers[length] = list.isEmpty ? nil : list
            pooledBytes -= length
            excess.append(buffer)
        }
        os_unfair_lock_unlock(&lock)
        for buffer in excess {
            free(buffer)
        }
    }

    static func reservation(forFrameBytes bytes: Int) -> Int {
        return max(0, bytes) * 2
    }

    static func length(_ size: Int) -> Int {
        return max(size, 1)
    }

    var pooled: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return pooledBytes
    }

    func take(_ size: Int) -> UnsafeMutableRawPointer? {
        let length = Self.length(size)
        os_unfair_lock_lock(&lock)
        if let buffer = buffers[length]?.popLast() {
            pooledBytes -= length
            os_unfair_lock_unlock(&lock)
            return buffer
        }
        os_unfair_lock_unlock(&lock)
        return malloc(length)
    }

    func give(_ buffer: UnsafeMutableRawPointer, size: Int) {
        let length = Self.length(size)
        os_unfair_lock_lock(&lock)
        guard pooledBytes + length <= byteLimit else {
            os_unfair_lock_unlock(&lock)
            free(buffer)
            return
        }
        buffers[length, default: []].append(buffer)
        pooledBytes += length
        lastReturn = CFAbsoluteTimeGetCurrent()
        let schedule = !trimScheduled
        trimScheduled = true
        os_unfair_lock_unlock(&lock)
        if schedule { scheduleTrim(after: idleTrim) }
    }

    func trim() {
        os_unfair_lock_lock(&lock)
        let released = buffers
        buffers = [:]
        pooledBytes = 0
        os_unfair_lock_unlock(&lock)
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
        os_unfair_lock_lock(&lock)
        let idle = CFAbsoluteTimeGetCurrent() - lastReturn
        guard idle >= idleTrim else {
            os_unfair_lock_unlock(&lock)
            scheduleTrim(after: idleTrim - idle)
            return
        }
        trimScheduled = false
        os_unfair_lock_unlock(&lock)
        trim()
    }

    func data(wrapping buffer: UnsafeMutableRawPointer, count: Int) -> Data {
        return Data(bytesNoCopy: buffer, count: count, deallocator: .custom { pointer, count in
            LottieFrameBufferPool.shared.give(pointer, size: count)
        })
    }
}

/// A player's claim on the pool's byte limit. Held only while the player can produce pooled frames: it is released
/// exactly once, on finish, stop or deinit, whichever comes first. Players whose frames go straight into IOSurfaces
/// never take one.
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
