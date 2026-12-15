import XCTest
import CoreVideo
@testable import LottiePlayer

final class VideoFormatDescriptionCacheTests: XCTestCase {
    private func buffer(_ width: Int, _ height: Int, _ format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, nil, &out)
        return out!
    }

    func testSameTrackReusesTheDescription() {
        let cache = VideoFormatDescriptionCache()
        let a = cache.formatDescription(for: buffer(64, 48))
        let b = cache.formatDescription(for: buffer(64, 48))
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
    }

    func testDimensionOrFormatChangeRecreates() {
        let cache = VideoFormatDescriptionCache()
        let a = cache.formatDescription(for: buffer(64, 48))
        let b = cache.formatDescription(for: buffer(128, 48))
        let c = cache.formatDescription(for: buffer(128, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))
        XCTAssertFalse(a === b)
        XCTAssertFalse(b === c)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(b!).width, 128)
    }

    func testResetRecreates() {
        let cache = VideoFormatDescriptionCache()
        let a = cache.formatDescription(for: buffer(64, 48))
        cache.reset()
        XCTAssertFalse(a === cache.formatDescription(for: buffer(64, 48)))
    }
}
