import XCTest
@testable import ImageDecodeServer

final class ImageDecodeWatchdogTests: XCTestCase {
    // The 1 s timer must run only while a decode is guarded (idle wakeups, 2026-12-15).
    func testTimerIsArmedOnlyWhileADecodeIsGuarded() {
        let watchdog = ImageDecodeWatchdog(limit: 5, terminate: { XCTFail("must not terminate") })
        XCTAssertFalse(watchdog.isArmed)
        watchdog.start()
        XCTAssertFalse(watchdog.isArmed, "nothing is guarded, so nothing ticks")
        watchdog.guarded(marker: nil) {
            XCTAssertTrue(watchdog.isArmed)
            watchdog.guarded(marker: nil) { XCTAssertTrue(watchdog.isArmed) }
            XCTAssertTrue(watchdog.isArmed)
        }
        XCTAssertFalse(watchdog.isArmed)
    }

    func testArmedTimerTerminatesAnOverdueDecode() {
        let terminated = expectation(description: "terminated by the armed timer")
        terminated.assertForOverFulfill = false
        let watchdog = ImageDecodeWatchdog(limit: 0.1, terminate: { terminated.fulfill() })
        watchdog.start()
        watchdog.guarded(marker: nil) { wait(for: [terminated], timeout: 10) }
    }
}
