import XCTest
@testable import MediaDecodeServer

final class MediaDecodeIdleTrimTests: XCTestCase {
    private final class Clock {
        var scheduled: [(delay: TimeInterval, work: DispatchWorkItem)] = []
        func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) -> DispatchWorkItem {
            let item = DispatchWorkItem(block: work)
            scheduled.append((delay, item))
            return item
        }
        /// Runs every scheduled item that was not cancelled.
        func fire() {
            for entry in scheduled where !entry.work.isCancelled { entry.work.perform() }
            scheduled.removeAll()
        }
    }

    func testTrimsOnceAfterTheLastStreamCloses() {
        let clock = Clock()
        var trims = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, schedule: clock.schedule, trim: { trims += 1 })
        idle.streamCountChanged(1)
        XCTAssertTrue(clock.scheduled.isEmpty, "nothing is scheduled while a stream is open")
        idle.streamCountChanged(0)
        XCTAssertEqual(clock.scheduled.map(\.delay), [5])
        clock.fire()
        XCTAssertEqual(trims, 1)
        clock.fire()
        XCTAssertEqual(trims, 1, "once per idle period")
    }

    func testANewStreamCancelsTheDeadline() {
        let clock = Clock()
        var trims = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, schedule: clock.schedule, trim: { trims += 1 })
        idle.streamCountChanged(1)
        idle.streamCountChanged(0)
        idle.streamCountChanged(1)
        clock.fire()
        XCTAssertEqual(trims, 0)
    }

    func testAStaleDeadlineDoesNothingAfterReopen() {
        let clock = Clock()
        var trims = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, schedule: clock.schedule, trim: { trims += 1 })
        idle.streamCountChanged(0)
        let stale = clock.scheduled.map(\.work)
        idle.streamCountChanged(1)
        stale.forEach { $0.perform() }   // even if a cancelled item still ran, the token check stops it
        XCTAssertEqual(trims, 0)
    }

    func testEachIdlePeriodTrimsAgain() {
        let clock = Clock()
        var trims = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, schedule: clock.schedule, trim: { trims += 1 })
        for _ in 0..<3 {
            idle.streamCountChanged(2)
            idle.streamCountChanged(1)
            idle.streamCountChanged(0)
            clock.fire()
        }
        XCTAssertEqual(trims, 3)
    }

    /// The service reports the stream budget's count: open and destroy drive the trigger, connections are irrelevant.
    func testStreamBudgetDrivesTheTrigger() {
        let clock = Clock()
        var trims = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, schedule: clock.schedule, trim: { trims += 1 })
        let budget = MediaDecodeStreamBudget(maximum: 4, didChange: { idle.streamCountChanged($0) })
        XCTAssertTrue(budget.reserve()); XCTAssertTrue(budget.reserve())
        budget.release()
        clock.fire()
        XCTAssertEqual(trims, 0, "one stream still open")
        budget.release()
        clock.fire()
        XCTAssertEqual(trims, 1)
    }

    /// Counts are reported in the order the budget changed: concurrent reserve/release can never deliver a stale 0
    /// after a 1 (which armed the trim during playback). Each report differs from the previous one by exactly 1.
    func testStreamCountsArriveInBudgetOrder() {
        let reportLock = NSLock()
        var reports: [Int] = []
        let budget = MediaDecodeStreamBudget(maximum: 1000, didChange: { count in
            reportLock.lock(); reports.append(count); reportLock.unlock()
        })
        DispatchQueue.concurrentPerform(iterations: 2000) { index in
            if index % 2 == 0 {
                if budget.reserve() { budget.release() }
            } else {
                if budget.reserve() { budget.release() }
            }
        }
        reportLock.lock(); defer { reportLock.unlock() }
        XCTAssertEqual(reports.last, 0)
        var previous = 0
        for count in reports {
            XCTAssertEqual(abs(count - previous), 1)
            previous = count
        }
    }
}
