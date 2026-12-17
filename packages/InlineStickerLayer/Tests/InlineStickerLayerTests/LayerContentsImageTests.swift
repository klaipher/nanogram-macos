import XCTest
import AppKit
import IOSurface
@testable import InlineStickerLayer

final class LayerContentsImageTests: XCTestCase {
    /// A real BGRA IOSurface; each pixel is filled by `pixel(x, y)` as (b, g, r, a) premultiplied.
    private func makeSurface(width: Int, height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) throws -> IOSurface {
        let properties: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .bytesPerElement: 4,
            .pixelFormat: 0x42475241
        ]
        let surface = try XCTUnwrap(IOSurface(properties: properties))
        surface.lock(options: [], seed: nil)
        let base = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let value = pixel(x, y)
                let offset = y * surface.bytesPerRow + x * 4
                base[offset] = value.0
                base[offset + 1] = value.1
                base[offset + 2] = value.2
                base[offset + 3] = value.3
            }
        }
        surface.unlock(options: [], seed: nil)
        return surface
    }

    /// Reads one pixel back as sRGB RGBA by drawing the image into a known bitmap.
    private func rgba(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = (y * image.width + x) * 4
        return Array(bytes[offset ..< offset + 4])
    }

    func testIOSurfaceContentsBecomeARealCGImageWithTheSurfacePixels() throws {
        let surface = try makeSurface(width: 24, height: 16, pixel: { x, y in
            x < 12 ? (0, 0, 255, 255) : (255, 0, 0, 255)
        })
        let image = try XCTUnwrap(LayerContentsImage.make(from: surface))
        XCTAssertEqual(CFGetTypeID(image), CGImage.typeID)
        XCTAssertEqual(image.width, 24)
        XCTAssertEqual(image.height, 16)
        let colorSpace = try XCTUnwrap(image.colorSpace)
        XCTAssertEqual(colorSpace.name as String?, CGColorSpace.sRGB as String)
        XCTAssertEqual(try rgba(image, x: 2, y: 3), [255, 0, 0, 255])
        XCTAssertEqual(try rgba(image, x: 20, y: 3), [0, 0, 255, 255])
    }

    func testHalfTransparentPixelsStayPremultiplied() throws {
        let surface = try makeSurface(width: 4, height: 4, pixel: { _, _ in (0, 0, 128, 128) })
        let image = try XCTUnwrap(LayerContentsImage.make(from: surface))
        XCTAssertEqual(image.alphaInfo, .premultipliedFirst)
        let pixel = try rgba(image, x: 1, y: 1)
        XCTAssertEqual(Int(pixel[0]), 128, accuracy: 2)
        XCTAssertEqual(pixel[1], 0)
        XCTAssertEqual(pixel[2], 0)
        XCTAssertEqual(Int(pixel[3]), 128, accuracy: 2)
    }

    func testImageIsACopyAndTheCacheFollowsTheSurfaceSeed() throws {
        let surface = try makeSurface(width: 8, height: 8, pixel: { _, _ in (0, 255, 0, 255) })
        let cache = LayerContentsImage.Cache()
        let first = try XCTUnwrap(cache.make(from: surface))
        XCTAssertTrue(try XCTUnwrap(cache.make(from: surface)) === first, "unchanged surface must not be copied again")
        surface.lock(options: [], seed: nil)
        surface.baseAddress.assumingMemoryBound(to: UInt8.self)[2] = 200
        surface.unlock(options: [], seed: nil)
        let second = try XCTUnwrap(cache.make(from: surface))
        XCTAssertFalse(second === first)
        XCTAssertEqual(try rgba(first, x: 0, y: 0), [0, 255, 0, 255], "an image taken earlier keeps its pixels")
        XCTAssertEqual(try rgba(second, x: 0, y: 0), [200, 255, 0, 255])
    }

    func testSurfaceTagsItsColorSpace() throws {
        let surface = try makeSurface(width: 4, height: 4, pixel: { _, _ in (10, 20, 30, 255) })
        let displayP3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        surface.setAttachment(try XCTUnwrap(displayP3.copyPropertyList()), forKey: kIOSurfaceColorSpace as String)
        let image = try XCTUnwrap(LayerContentsImage.make(from: surface))
        XCTAssertEqual(image.colorSpace?.name as String?, CGColorSpace.displayP3 as String)
    }

    func testNonBGRASurfacesAreRejected() throws {
        let properties: [IOSurfacePropertyKey: Any] = [.width: 4, .height: 4, .bytesPerElement: 1, .pixelFormat: 0x4C303038 /* L008 */]
        let surface = try XCTUnwrap(IOSurface(properties: properties))
        XCTAssertNil(LayerContentsImage.make(from: surface))
    }

    func testCGImageContentsPassThrough() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let source = try XCTUnwrap(context.makeImage())
        XCTAssertTrue(try XCTUnwrap(LayerContentsImage.make(from: source)) === source)
        XCTAssertTrue(try XCTUnwrap(LayerContentsImage.Cache().make(from: source)) === source)
    }

    func testOtherContentsAreRejected() {
        XCTAssertNil(LayerContentsImage.make(from: "not an image"))
        XCTAssertNil(LayerContentsImage.make(from: NSObject()))
        XCTAssertNil(LayerContentsImage.Cache().make(from: NSObject()))
    }
}
