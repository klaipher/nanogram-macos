import XCTest
@testable import LottiePlayer

final class FrameBufferOwnershipTests: XCTestCase {
    func testWrappedDataReturnsToItsOriginatingPool() throws {
        let pool = LottieFrameBufferPool(byteLimit: 4096, idleTrim: 30)
        defer { pool.trim() }
        try autoreleasepool {
            let buffer = try XCTUnwrap(pool.take(4096))
            let data = pool.data(wrapping: buffer, count: 4096)
            XCTAssertEqual(pool.pooled, 0)
            XCTAssertEqual(data.count, 4096)
        }
        XCTAssertEqual(pool.pooled, 4096)
    }

    func testConcurrentReservationsReturnToBaseLimit() {
        let pool = LottieFrameBufferPool(byteLimit: 4096, ceilingByteLimit: 65536, idleTrim: 30)
        defer { pool.trim() }
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0 ..< 500 {
                let claim = LottieFrameReservation(pool: pool, frameBytes: 4096)
                if let buffer = pool.take(4096) {
                    pool.give(buffer, size: 4096)
                }
                claim.release()
            }
        }
        XCTAssertEqual(pool.currentByteLimit, 4096)
        XCTAssertLessThanOrEqual(pool.pooled, 4096)
    }

    func testTrimReleasesManySameSizeBuffers() {
        let limit = 4096 * 4096
        let pool = LottieFrameBufferPool(byteLimit: 4096, ceilingByteLimit: limit, idleTrim: 30)
        defer { pool.trim() }
        pool.reserve(limit)
        let buffers = (0 ..< 4096).compactMap { _ in pool.take(4096) }
        for buffer in buffers { pool.give(buffer, size: 4096) }
        XCTAssertEqual(pool.pooled, limit)
        let start = CFAbsoluteTimeGetCurrent()
        pool.releaseReservation(limit)
        print("pool trim ms", (CFAbsoluteTimeGetCurrent() - start) * 1000)
        XCTAssertEqual(pool.pooled, 4096)
    }
}
