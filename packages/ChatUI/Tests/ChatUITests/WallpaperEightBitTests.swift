import XCTest
import AppKit
import ImageIO
import ImageDecodeXPC
import TelegramMediaUtils

final class WallpaperEightBitTests: XCTestCase {

    private var directory: String!

    override func setUp() {
        super.setUp()
        directory = NSTemporaryDirectory() + "wallpaper-8bit-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
        super.tearDown()
    }

    private func patternMask(bitsPerComponent: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let info = bitsPerComponent == 16 ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let context = CGContext(data: nil, width: 400, height: 800, bitsPerComponent: bitsPerComponent, bytesPerRow: 0, space: space, bitmapInfo: info)!
        context.setShouldAntialias(true)
        for i in 0 ..< 40 {
            let x = CGFloat((i * 37) % 360), y = CGFloat((i * 53) % 760)
            context.setFillColor(CGColor(colorSpace: space, components: [0, 0, 0, CGFloat(i % 10 + 1) / 10])!)
            context.fillEllipse(in: CGRect(x: x, y: y, width: 23.5, height: 31.25))
            context.setStrokeColor(CGColor(colorSpace: space, components: [0, 0, 0, 0.7])!)
            context.setLineWidth(1.5)
            context.stroke(CGRect(x: y / 2, y: x * 2, width: 17.3, height: 9.7))
        }
        return context.makeImage()!
    }

    private func writePNG(_ image: CGImage, name: String) -> String {
        let path = directory + "/" + name
        let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return path
    }

    private func decode(_ path: String) -> CGImage {
        let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)!
    }

    private func displayPixels(_ image: CGImage) -> [UInt8] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
    }

    private func localChannelDepth(_ path: String) -> Int? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        return properties[kCGImagePropertyDepth] as? Int
    }

    private func skipUnlessImageDecodeServiceIsEmbedded() throws {
        let host = Bundle.main.bundleURL
        let service = host.appendingPathComponent("Contents/XPCServices/\(ImageDecodeLimits.bundleName)")
        try XCTSkipIf(Bundle(url: service)?.bundleIdentifier == nil, "\(ImageDecodeLimits.bundleName) is not embedded in the test host \(host.path): imageChannelDepth, rewritePNGWithEightBitChannels and migrateWallpapersToEightBitChannels read wallpapers only through ImageDecodeClient.shared, which connects to that XPC service, so no wallpaper can be probed or re-encoded in this process")
    }

    private func onDecodeQueue<T>(_ body: @escaping () -> T) -> T? {
        var result: T?
        let done = expectation(description: "image decode queue")
        ImageDecodeClient.synchronousQueue.async {
            result = body()
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return result
    }

    private func assertEightBitCopy(_ after: CGImage, of before: CGImage, pixelsBefore: [UInt8], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(after.bitsPerComponent, 8, file: file, line: line)
        XCTAssertEqual(after.width, before.width, file: file, line: line)
        XCTAssertEqual(after.height, before.height, file: file, line: line)
        XCTAssertEqual(after.colorSpace?.name, before.colorSpace?.name, file: file, line: line)
        XCTAssertEqual(after.bytesPerRow * after.height * 2, before.bytesPerRow * before.height, "the decoded wallpaper takes half the memory", file: file, line: line)

        let pixelsAfter = displayPixels(after)
        XCTAssertEqual(pixelsAfter.count, pixelsBefore.count, file: file, line: line)
        var maxDifference = 0
        for (old, new) in zip(pixelsBefore, pixelsAfter) {
            maxDifference = max(maxDifference, abs(Int(old) - Int(new)))
        }
        XCTAssertLessThanOrEqual(maxDifference, 1, file: file, line: line)
        XCTAssertGreaterThan(Set(pixelsAfter).count, 50, "the fixture has real anti-aliased alpha", file: file, line: line)
    }

    func testSixteenBitMaskConvertsToEightBitWithTheSamePixels() throws {
        let path = writePNG(patternMask(bitsPerComponent: 16), name: "light_isDark__0.png")
        XCTAssertEqual(localChannelDepth(path), 16)
        let before = decode(path)
        let converted = try XCTUnwrap(imageWithEightBitChannels(before))
        assertEightBitCopy(converted, of: before, pixelsBefore: displayPixels(before))
    }

    func testSixteenBitMaskIsRewrittenAsEightBitWithTheSamePixels() throws {
        try skipUnlessImageDecodeServiceIsEmbedded()
        let path = writePNG(patternMask(bitsPerComponent: 16), name: "light_isDark__0.png")
        let depthBefore = onDecodeQueue { imageChannelDepth(atPath: path) }
        XCTAssertEqual(depthBefore, 16)
        let before = decode(path)
        let pixelsBefore = displayPixels(before)

        let rewritten = onDecodeQueue { rewritePNGWithEightBitChannels(atPath: path) }
        XCTAssertEqual(rewritten, true)

        let depthAfter = onDecodeQueue { imageChannelDepth(atPath: path) }
        XCTAssertEqual(depthAfter, 8)
        assertEightBitCopy(decode(path), of: before, pixelsBefore: pixelsBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".8bit"))
    }

    func testEightBitFilesAreLeftAlone() throws {
        let path = writePNG(patternMask(bitsPerComponent: 8), name: "dark_isDark__1.png")
        XCTAssertNil(imageWithEightBitChannels(decode(path)))
        try skipUnlessImageDecodeServiceIsEmbedded()
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
        let rewritten = onDecodeQueue { rewritePNGWithEightBitChannels(atPath: path) }
        XCTAssertEqual(rewritten, false)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), bytes)
    }

    func testMigrationRewritesOnlySixteenBitPNGs() throws {
        try skipUnlessImageDecodeServiceIsEmbedded()
        let sixteen = writePNG(patternMask(bitsPerComponent: 16), name: "a_isDark__0.png")
        let eight = writePNG(patternMask(bitsPerComponent: 8), name: "a_isDark__1.png")
        let metadata = directory + "/a-gift-metadata.json"
        try Data("{}".utf8).write(to: URL(fileURLWithPath: metadata))
        let eightBytes = try Data(contentsOf: URL(fileURLWithPath: eight))

        let firstLaunch = onDecodeQueue { migrateWallpapersToEightBitChannels(directory: self.directory) }
        XCTAssertEqual(firstLaunch, 1)
        let depthAfter = onDecodeQueue { imageChannelDepth(atPath: sixteen) }
        XCTAssertEqual(depthAfter, 8)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: eight)), eightBytes)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: metadata)), Data("{}".utf8))
        let secondLaunch = onDecodeQueue { migrateWallpapersToEightBitChannels(directory: self.directory) }
        XCTAssertEqual(secondLaunch, 0, "a second launch has nothing to do")
    }

    func testMissingDirectoryIsHarmless() {
        XCTAssertEqual(migrateWallpapersToEightBitChannels(directory: directory + "/missing"), 0)
    }
}
