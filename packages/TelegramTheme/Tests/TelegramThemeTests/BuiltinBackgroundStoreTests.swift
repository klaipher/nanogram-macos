import XCTest
import Cocoa
@testable import TelegramTheme

final class BuiltinBackgroundStoreTests: XCTestCase {
    private func image() -> NSImage {
        return NSImage(size: NSSize(width: 4, height: 4))
    }

    func testConcurrentCallersRenderOnce() {
        let store = BuiltinBackgroundStore()
        let renders = NSLock()
        var count = 0
        var results: [NSImage?] = []
        let group = DispatchGroup()
        let resultsLock = NSLock()
        for _ in 0 ..< 8 {
            group.enter()
            DispatchQueue.global().async {
                let result = store.image(isDark: false, render: {
                    renders.lock()
                    count += 1
                    renders.unlock()
                    Thread.sleep(forTimeInterval: 0.05)
                    return self.image()
                })
                resultsLock.lock()
                results.append(result)
                resultsLock.unlock()
                group.leave()
            }
        }
        group.wait()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(results.count, 8)
        XCTAssertTrue(results.allSatisfy { $0 === results[0] })
    }

    func testAFailedRenderIsNotCachedAndTheNextCallerRendersAgain() {
        let store = BuiltinBackgroundStore()
        XCTAssertNil(store.image(isDark: true, render: { nil }))
        XCTAssertTrue(store.needsRender(isDark: true))
        XCTAssertNotNil(store.image(isDark: true, render: { self.image() }))
        XCTAssertFalse(store.needsRender(isDark: true))
    }

    func testReleaseDropsTheHeldImageAndRemembersToRestoreIt() {
        let store = BuiltinBackgroundStore()
        weak var weakImage: NSImage?
        autoreleasepool {
            let value = store.image(isDark: false, render: { self.image() })
            weakImage = value
        }
        XCTAssertNotNil(weakImage)
        store.releaseHeld()
        XCTAssertNil(weakImage)
        XCTAssertTrue(store.needsRender(isDark: false))
        XCTAssertTrue(store.takeReleased(isDark: false))
        XCTAssertFalse(store.takeReleased(isDark: false))
    }

    func testAHeldImageSurvivesAReleaseOnlyWhileSomeoneUsesIt() {
        let store = BuiltinBackgroundStore()
        let used = store.image(isDark: false, render: { self.image() })
        store.releaseHeld()
        XCTAssertTrue(store.cached(isDark: false) === used)
        XCTAssertFalse(store.takeReleased(isDark: false))
    }
}
