import XCTest
import CoreVideo
@testable import MediaDecodeXPC

final class MediaDecodeScratchPoolTests: XCTestCase {
    func testReturnedBufferIsReusedForTheSameSize() {
        let pool = MediaDecodeScratchPool(capacity: 2)
        var first = pool.take(count: 64)
        first[0] = 9
        pool.give(first)
        XCTAssertEqual(pool.count, 1)
        let second = pool.take(count: 64)
        XCTAssertEqual(second[0], 9)
        XCTAssertEqual(pool.count, 0)
    }

    func testPoolIsBoundedAndEvictsTheLeastRecentlyGivenSize() {
        let pool = MediaDecodeScratchPool(capacity: 2, idleTrimAfter: 60)
        pool.give(Data(count: 8))
        pool.give(Data(count: 8))
        pool.give(Data(count: 16))
        XCTAssertEqual(pool.count, 2)
        XCTAssertEqual(pool.residentBytes, 24)
        XCTAssertEqual(pool.take(count: 16).count, 16)
        XCTAssertEqual(pool.count, 1, "the new size was kept: the stale 8-byte buffer made room for it")
    }

    func testStaleSizesDoNotBlockTheSizesInUse() {
        let pool = MediaDecodeScratchPool(capacity: 2, idleTrimAfter: 60)
        pool.give(Data(count: 100))
        pool.give(Data(count: 200))
        for _ in 0 ..< 3 {
            var buffer = pool.take(count: 300)
            buffer[0] = 7
            pool.give(buffer)
        }
        var reused = pool.take(count: 300)
        XCTAssertEqual(reused[0], 7)
        reused[0] = 0
        XCTAssertLessThanOrEqual(pool.count, 1)
    }

    func testLargeScratchCannotStayResidentWhileSmallFramesArePlaying() {
        let pool = MediaDecodeScratchPool(capacity: 2)
        let frame = 1920 * 1080 * 4
        pool.give(Data(count: 4096 * 4096 * 4))
        for _ in 0 ..< 4 {
            pool.give(pool.take(count: frame))
        }
        XCTAssertEqual(pool.residentBytes, frame)
        pool.give(Data(count: frame))
        XCTAssertEqual(pool.residentBytes, 2 * frame)
        pool.give(Data(count: 1280 * 1920 * 4))
        XCTAssertLessThanOrEqual(pool.residentBytes, 16 * 1024 * 1024)
    }

    func testTrimReleasesEverything() {
        let pool = MediaDecodeScratchPool(capacity: 2, idleTrimAfter: 60)
        pool.give(Data(count: 1024))
        pool.give(Data(count: 2048))
        pool.trim()
        XCTAssertEqual(pool.count, 0)
        XCTAssertEqual(pool.residentBytes, 0)
    }

    func testIdlePoolTrimsItselfAndBusyPoolDoesNot() throws {
        let pool = MediaDecodeScratchPool(capacity: 2, idleTrimAfter: 0.2)
        pool.give(Data(count: 64))
        let busyUntil = Date().addingTimeInterval(0.5)
        while Date() < busyUntil {
            pool.give(pool.take(count: 64))
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(pool.count, 1, "used within the idle window: kept")
        let deadline = Date().addingTimeInterval(3)
        while pool.count > 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(pool.count, 0, "idle: released")
    }

    /// Fake only in the timer: it counts how often the pool asks for one. A thousand gives are one pending timer, and a
    /// busy pool keeps its buffers when that timer fires; an idle one drops them and arms again on the next give.
    func testManyGivesShareOneIdleTimer() {
        var timers: [() -> Void] = []
        let pool = MediaDecodeScratchPool(capacity: 2, idleTrimAfter: 0.05, schedule: { _, block in
            timers.append(block)
        })
        for _ in 0 ..< 1000 {
            pool.give(pool.take(count: 64))
        }
        XCTAssertEqual(timers.count, 1)
        timers.removeFirst()()
        XCTAssertEqual(pool.count, 1, "used within the idle window: kept")
        XCTAssertEqual(timers.count, 1, "the timer re-armed itself for the rest of the idle time")
        Thread.sleep(forTimeInterval: 0.1)
        timers.removeFirst()()
        XCTAssertEqual(pool.count, 0, "idle: released")
        XCTAssertTrue(timers.isEmpty)
        pool.give(Data(count: 64))
        XCTAssertEqual(timers.count, 1, "armed again after a trim")
    }

    private func bgraBuffer(width: Int, height: Int, value: UInt8) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let created = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(created, [])
        if let base = CVPixelBufferGetBaseAddress(created) {
            memset(base, Int32(clamping: value), CVPixelBufferGetBytesPerRow(created) * height)
        }
        CVPixelBufferUnlockBaseAddress(created, [])
        return created
    }

    func testConvertingIntoCallerStorageReusesItAndMatchesTheAllocatingVariant() throws {
        let buffer = try bgraBuffer(width: 8, height: 8, value: 200)
        let expected = try XCTUnwrap(MediaDecodePixels.webm(buffer, width: 4, height: 4, bytesPerRow: 16, unpremultiply: false))
        var storage = Data(count: 64)
        storage[0] = 1
        XCTAssertTrue(MediaDecodePixels.webm(buffer, width: 4, height: 4, bytesPerRow: 16, unpremultiply: false, into: &storage))
        XCTAssertEqual(storage, expected)
        XCTAssertEqual(storage.count, 64)
    }

    func testRepeatedScaledConversionsDoNotGrowTheScratchPool() throws {
        let buffer = try bgraBuffer(width: 8, height: 8, value: 50)
        let before = MediaDecodeScratchPool.shared.count
        for _ in 0 ..< 20 {
            _ = MediaDecodePixels.webm(buffer, width: 4, height: 4, bytesPerRow: 16, unpremultiply: false)
        }
        XCTAssertLessThanOrEqual(MediaDecodeScratchPool.shared.count, max(before, 2))
    }
}
