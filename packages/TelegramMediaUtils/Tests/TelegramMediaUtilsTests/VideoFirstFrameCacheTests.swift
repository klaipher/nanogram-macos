import AppKit
import XCTest
import SwiftSignalKit
@testable import TelegramMediaUtils

final class VideoFirstFrameCacheTests: XCTestCase {
    func testStalledOptionalFrameFallsBackOnceAndDisposesSource() {
        let disposed = expectation(description: "cancelled decode")
        let done = expectation(description: "ready to send without thumbnail")
        let stalled = Signal<Int?, NoError> { _ in
            ActionDisposable { disposed.fulfill() }
        }
        let request = boundedVideoPreparation(stalled, seconds: 0.02).start(next: { value in
            XCTAssertNil(value)
            done.fulfill()
        })
        defer { request.dispose() }
        wait(for: [done, disposed], timeout: 3)
    }

    func testImmediateAndEmptySourcesEachDeliverOnce() {
        var seen = [Int?]()
        for signal in [Signal<Int?, NoError>.single(7), .complete()] {
            let request = boundedVideoPreparation(signal, seconds: 1).start(next: { seen.append($0) })
            request.dispose()
        }
        XCTAssertEqual(seen, [7, nil])
    }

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
