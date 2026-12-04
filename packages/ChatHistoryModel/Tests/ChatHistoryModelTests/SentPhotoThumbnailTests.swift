import XCTest
import CoreGraphics
import ImageIO
import Mozjpeg
import TelegramUtils
import ImageDecodeXPC
import ImageDecodeServer
@testable import ChatHistoryModel

final class SentPhotoThumbnailTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!

    override func setUp() {
        super.setUp()
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        setJPEGPreservesWideGamut(false)
        client = nil
        service.invalidateAll()
        listener.invalidate()
        listener = nil
        service = nil
        super.tearDown()
    }

    private func photo(_ name: CFString, type: CFString, width: Int = 400, height: Int = 300) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: name))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [1, 0, 0, 1])))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0, 1, 0, 1])))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func thumbnail(_ data: Data, maxPixelSize: CGFloat = 200) -> CGImage? {
        guard let client = self.client else {
            XCTFail("no decode client")
            return nil
        }
        let done = expectation(description: "wide-gamut thumbnail")
        var image: CGImage?
        DispatchQueue.global(qos: .userInitiated).async {
            image = SentPhotoThumbnail.wideGamutImage(data: data, maxPixelSize: maxPixelSize, client: client)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        return image
    }

    private func profileName(_ jpeg: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        return properties[kCGImagePropertyProfileName] as? String
    }

    private func hasICCProfile(_ jpeg: Data) -> Bool {
        return jpeg.range(of: Data("ICC_PROFILE".utf8)) != nil
    }

    func testSwitchOffLeavesThePhotoToTheDefaultSRGBThumbnail() throws {
        setJPEGPreservesWideGamut(false)
        XCTAssertNil(thumbnail(try photo(CGColorSpace.displayP3, type: "public.jpeg" as CFString)))
    }

    func testDisplayP3JPEGIsSentWithItsProfileWhenTheSwitchIsOn() throws {
        setJPEGPreservesWideGamut(true)
        let image = try XCTUnwrap(thumbnail(try photo(CGColorSpace.displayP3, type: "public.jpeg" as CFString)))
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(image.bitsPerComponent, 8)
        XCTAssertEqual(max(image.width, image.height), 200)
        let jpeg = try XCTUnwrap(compressImageToJPEG(image, quality: 0.75))
        XCTAssertTrue(hasICCProfile(jpeg))
        XCTAssertEqual(profileName(jpeg), "Display P3")
    }

    func testDisplayP3PNGIsSentWithItsProfileWhenTheSwitchIsOn() throws {
        setJPEGPreservesWideGamut(true)
        let image = try XCTUnwrap(thumbnail(try photo(CGColorSpace.displayP3, type: "public.png" as CFString)))
        let jpeg = try XCTUnwrap(compressImageToJPEG(image, quality: 0.75))
        XCTAssertEqual(profileName(jpeg), "Display P3")
    }

    func testSRGBPhotoStaysWithoutAProfileWhenTheSwitchIsOn() throws {
        setJPEGPreservesWideGamut(true)
        guard let image = thumbnail(try photo(CGColorSpace.sRGB, type: "public.jpeg" as CFString)) else {
            return
        }
        XCTAssertFalse(image.bitmapInfo.contains(.floatComponents))
        let jpeg = try XCTUnwrap(compressImageToJPEG(image, quality: 0.75))
        XCTAssertFalse(hasICCProfile(jpeg))
    }

    func testAProfileWithoutANamedSpaceFallsBackInsteadOfAFloatImage() throws {
        setJPEGPreservesWideGamut(true)
        XCTAssertNil(thumbnail(try photo(CGColorSpace.rommrgb, type: "public.png" as CFString)))
    }

    func testAnOutOfRangeSizeIsNotRequested() throws {
        setJPEGPreservesWideGamut(true)
        let data = try photo(CGColorSpace.displayP3, type: "public.jpeg" as CFString)
        XCTAssertNil(thumbnail(data, maxPixelSize: 0))
        XCTAssertNil(thumbnail(data, maxPixelSize: .infinity))
        XCTAssertNil(thumbnail(data, maxPixelSize: CGFloat(ImageDecodeLimits.maximumSide + 1)))
    }
}
