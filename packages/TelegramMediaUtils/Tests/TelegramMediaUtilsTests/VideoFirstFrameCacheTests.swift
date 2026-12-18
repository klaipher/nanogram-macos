import AppKit
import XCTest
import SwiftSignalKit
@testable import TelegramMediaUtils

final class VideoFirstFrameCacheTests: XCTestCase {
    func testFailedDecodeCompletesWithoutAPath() {
        let done = expectation(description: "unavailable source")
        let disposable = scaledVideoFirstFrame(size: CGSize(width: 40, height: 40), read: { nil }).start(next: { _ in
            XCTFail("Missing source returned a preview")
        }, completed: {
            done.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
    }

    func testInvalidDimensionsDoNotReadTheImage() {
        let done = expectation(description: "invalid dimensions")
        let disposable = scaledVideoFirstFrame(size: CGSize(width: CGFloat.infinity, height: 1), read: {
            XCTFail("Invalid target must not read an image")
            return nil
        }).start(next: { _ in
            XCTFail("Invalid size returned a preview")
        }, completed: {
            done.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
    }
}
