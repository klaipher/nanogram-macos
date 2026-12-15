import XCTest
import MediaDecodeTransport
@testable import MediaDecodeServer

final class MediaDecodeWatchdogTests: XCTestCase {
    func testWaitingForInputDoesNotConsumeTheDecodeDeadlineOrAttributePoison() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        var now: TimeInterval = 0
        var terminations = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            now = 0.25
            watchdog.suspend(marker: marker)
            now = 100
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            XCTAssertEqual(MDAtomicLoad32(marker), 0)
            watchdog.resume(marker: marker)
            XCTAssertEqual(MDAtomicLoad32(marker), 1)
            now = 100.5
            watchdog.check()
            XCTAssertEqual(terminations, 0)
        }
        XCTAssertEqual(MDAtomicLoad32(marker), 0)
    }

    func testWatchdogTimeoutIsNotDurableCrashEvidence() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        var now: TimeInterval = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: {})
        watchdog.guarded(marker: marker) {
            now = 2
            watchdog.check()
            XCTAssertNotEqual(MDAtomicLoad32(marker), 2)
        }
    }

    func testOnlyExpiredActiveItemGetsTransientTimeoutMarker() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        var now: TimeInterval = 0
        var terminations = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            XCTAssertEqual(MDAtomicLoad32(marker), 1)
            now = 0.5
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            now = 2
            watchdog.check()
            XCTAssertEqual(terminations, 1)
            XCTAssertEqual(MDAtomicLoad32(marker), 3)
        }
        XCTAssertEqual(MDAtomicLoad32(marker), 3)
        watchdog.check()
        XCTAssertEqual(terminations, 1)
    }

    func testSuccessClearsBusyMarker() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = MediaDecodeWatchdog(limit: 1, terminate: { XCTFail("success must not terminate") })
        watchdog.guarded(marker: marker) {}
        XCTAssertEqual(MDAtomicLoad32(marker), 0)
    }

    // The timer must run only while a guarded call is active, suspended or not (idle wakeups, 2026-12-15).
    func testTimerIsArmedOnlyWhileAGuardedCallRuns() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = MediaDecodeWatchdog(limit: 1, terminate: { XCTFail("must not terminate") })
        XCTAssertFalse(watchdog.isArmed)
        watchdog.start()
        XCTAssertFalse(watchdog.isArmed, "nothing is guarded, so nothing ticks")
        watchdog.guarded(marker: marker) {
            XCTAssertTrue(watchdog.isArmed)
            watchdog.suspend(marker: marker)
            XCTAssertTrue(watchdog.isArmed, "a suspended call still owns the timer, or a read loop would starve it")
            watchdog.resume(marker: marker)
            XCTAssertTrue(watchdog.isArmed)
        }
        XCTAssertFalse(watchdog.isArmed)
    }

    func testTimerStaysArmedUntilTheLastOverlappingCallFinishes() {
        let first = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        let second = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        first.initialize(to: 0); second.initialize(to: 0)
        defer { first.deinitialize(count: 1); first.deallocate(); second.deinitialize(count: 1); second.deallocate() }
        let watchdog = MediaDecodeWatchdog(limit: 1, terminate: {})
        watchdog.start()
        watchdog.guarded(marker: first) {
            watchdog.guarded(marker: second) { XCTAssertTrue(watchdog.isArmed) }
            XCTAssertTrue(watchdog.isArmed)
        }
        XCTAssertFalse(watchdog.isArmed)
    }

    func testExpiryTerminatesThroughTheTimerWhenStartPrecedesTheGuardedCall() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let terminated = expectation(description: "terminated by the armed timer")
        terminated.assertForOverFulfill = false
        let watchdog = MediaDecodeWatchdog(limit: 0.05, terminate: { terminated.fulfill() })
        watchdog.start()
        watchdog.guarded(marker: marker) {
            wait(for: [terminated], timeout: 5)
        }
    }

    func testGuardedCallThatStartsBeforeStartIsArmedByStart() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let terminated = expectation(description: "terminated by the timer armed in start()")
        terminated.assertForOverFulfill = false
        let watchdog = MediaDecodeWatchdog(limit: 0.05, terminate: { terminated.fulfill() })
        watchdog.guarded(marker: marker) {
            XCTAssertFalse(watchdog.isArmed, "no timer exists before start()")
            watchdog.start()
            XCTAssertTrue(watchdog.isArmed)
            wait(for: [terminated], timeout: 5)
        }
    }

    // A decode that computes in short slices between input reads (each read suspends and resumes, as
    // MediaDecodeInputReader does) must still be killed by the timer, not only when guarded() returns.
    func testComputeSlicesBetweenInputReadsStillExpireThroughTheTimer() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let lock = NSLock()
        var killed = false
        let watchdog = MediaDecodeWatchdog(limit: 0.1, terminate: { lock.lock(); killed = true; lock.unlock() })
        watchdog.start()
        let started = ProcessInfo.processInfo.systemUptime
        let killedByTimer: Bool = watchdog.guarded(marker: marker) {
            while ProcessInfo.processInfo.systemUptime - started < 2 {
                lock.lock(); let done = killed; lock.unlock()
                if done { break }
                let slice = ProcessInfo.processInfo.systemUptime
                while ProcessInfo.processInfo.systemUptime - slice < 0.003 {}
                watchdog.suspend(marker: marker)
                usleep(200)
                watchdog.resume(marker: marker)
            }
            lock.lock(); defer { lock.unlock() }
            return killed
        }
        XCTAssertTrue(killedByTimer, "unsuspended work past the limit was not killed before guarded() returned")
    }
}
