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

    func testPoolIsBoundedAndSkipsOtherSizes() {
        let pool = MediaDecodeScratchPool(capacity: 2)
        pool.give(Data(count: 8))
        pool.give(Data(count: 8))
        pool.give(Data(count: 8))
        XCTAssertEqual(pool.count, 2)
        XCTAssertEqual(pool.take(count: 16).count, 16)
        XCTAssertEqual(pool.count, 2)
    }

    private func bgraBuffer(width: Int, height: Int, value: UInt8) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let created = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(created, [])
        if let base = CVPixelBufferGetBaseAddress(created) {
            memset(base, Int32(value), CVPixelBufferGetBytesPerRow(created) * height)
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
