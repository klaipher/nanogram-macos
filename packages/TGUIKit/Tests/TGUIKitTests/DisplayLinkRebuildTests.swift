import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

private final class CountingDisplayLinkSource: SharedDisplayLinkSource {
    var onFrame: ((Double, Double) -> Void)?
    let maximumFramesPerSecond: Int = 60
    var isPaused: Bool = true

    func setScreen(_ screen: NSScreen?) {
    }

    func apply(_ plan: DisplayLinkRatePlan) {
    }
}

final class DisplayLinkRebuildTests: XCTestCase {
    func testRebuildReplacesTheSourceAndKeepsTicking() {
        var made: [CountingDisplayLinkSource] = []
        let driver = SharedDisplayLinkDriver(makeSource: {
            let source = CountingDisplayLinkSource()
            made.append(source)
            return source
        })
        var ticks = 0
        let link = driver.add(framesPerSecond: .max, { _ in ticks += 1 })
        XCTAssertEqual(made.count, 1)
        XCTAssertFalse(made[0].isPaused)

        driver.rebuildSource()

        XCTAssertEqual(made.count, 2)
        XCTAssertTrue(made[0].isPaused)
        XCTAssertFalse(made[1].isPaused)
        made[1].onFrame?(10.0, 10.0 + 1.0 / 60.0)
        XCTAssertEqual(ticks, 1)
        made[0].onFrame?(10.1, 10.1 + 1.0 / 60.0)
        XCTAssertEqual(ticks, 1)
        withExtendedLifetime(link) {}
    }

    func testRebuildWithNothingRequestedMakesNoSource() {
        var made = 0
        let driver = SharedDisplayLinkDriver(makeSource: {
            made += 1
            return CountingDisplayLinkSource()
        })
        driver.rebuildSource()
        XCTAssertEqual(made, 0)
    }
}
