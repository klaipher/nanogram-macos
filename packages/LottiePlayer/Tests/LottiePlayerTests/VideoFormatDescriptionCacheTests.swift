import XCTest
import CoreMedia
import CoreVideo
@testable import LottiePlayer

final class VideoFormatDescriptionCacheTests: XCTestCase {
    private func buffer(_ width: Int, _ height: Int, _ format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, nil, &out)
        return try XCTUnwrap(out)
    }

    func testSameTrackReusesTheDescription() throws {
        let cache = VideoFormatDescriptionCache()
        let a = cache.formatDescription(for: try buffer(64, 48))
        let b = cache.formatDescription(for: try buffer(64, 48))
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
    }

    func testDimensionOrFormatChangeRecreates() throws {
        let cache = VideoFormatDescriptionCache()
        let a = cache.formatDescription(for: try buffer(64, 48))
        let b = cache.formatDescription(for: try buffer(128, 48))
        let c = cache.formatDescription(for: try buffer(128, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))
        XCTAssertFalse(a === b)
        XCTAssertFalse(b === c)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(try XCTUnwrap(b)).width, 128)
    }

    func testResetRecreates() throws {
        let cache = VideoFormatDescriptionCache()
        let a = cache.formatDescription(for: try buffer(64, 48))
        cache.reset()
        XCTAssertFalse(a === cache.formatDescription(for: try buffer(64, 48)))
    }

    func testChromaLocationOnlyChangeRecreates() throws {
        let cache = VideoFormatDescriptionCache()
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let left = try buffer(64, 48, format)
        CVBufferSetAttachment(left, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Left, .shouldPropagate)
        let center = try buffer(64, 48, format)
        CVBufferSetAttachment(center, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Center, .shouldPropagate)
        let a = cache.formatDescription(for: left)
        let b = cache.formatDescription(for: center)
        XCTAssertNotNil(a)
        XCTAssertFalse(a === b)
        XCTAssertTrue(b === cache.formatDescription(for: center))
    }
}
