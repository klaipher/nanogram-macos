import XCTest
import AppKit
import CoreImage
import CoreVideo
import IOSurface
@testable import InlineStickerLayer

final class LayerContentsImageTests: XCTestCase {
    private func makeSurface(width: Int, height: Int) throws -> IOSurface {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        let pixelBuffer = try XCTUnwrap(status == kCVReturnSuccess ? buffer : nil)
        CIContext().render(CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height)), to: pixelBuffer)
        return try XCTUnwrap(CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue())
    }

    func testIOSurfaceContentsBecomeARealCGImage() throws {
        let surface = try makeSurface(width: 24, height: 16)
        let image = try XCTUnwrap(LayerContentsImage.make(from: surface))
        XCTAssertEqual(CFGetTypeID(image), CGImage.typeID)
        XCTAssertEqual(image.width, 24)
        XCTAssertEqual(image.height, 16)
        XCTAssertNotNil(image.colorSpace)
    }

    func testCGImageContentsPassThrough() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let source = try XCTUnwrap(context.makeImage())
        let image = try XCTUnwrap(LayerContentsImage.make(from: source))
        XCTAssertTrue(image === source)
    }

    func testOtherContentsAreRejected() {
        XCTAssertNil(LayerContentsImage.make(from: "not an image"))
        XCTAssertNil(LayerContentsImage.make(from: NSObject()))
    }
}
