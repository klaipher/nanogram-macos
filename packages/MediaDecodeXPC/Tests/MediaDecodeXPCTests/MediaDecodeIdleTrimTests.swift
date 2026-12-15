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
        /// Runs every scheduled item that was not cancelled, in delay order.
        func fire() {
            for entry in scheduled.sorted(by: { $0.delay < $1.delay }) where !entry.work.isCancelled { entry.work.perform() }
            scheduled.removeAll()
        }
    }

    func testTrimsThenExitsAfterTheLastConnectionCloses() {
        let clock = Clock()
        var trims = 0, exits = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, exitAfter: 45, schedule: clock.schedule, trim: { trims += 1 }, terminate: { exits += 1 })
        idle.connectionOpened()
        XCTAssertTrue(clock.scheduled.isEmpty, "nothing is scheduled while a connection is open")
        idle.connectionClosed()
        XCTAssertEqual(clock.scheduled.map(\.delay), [5, 45])
        clock.fire()
        XCTAssertEqual(trims, 1)
        XCTAssertEqual(exits, 1)
    }

    func testANewConnectionCancelsTheDeadlines() {
        let clock = Clock()
        var trims = 0, exits = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, exitAfter: 45, schedule: clock.schedule, trim: { trims += 1 }, terminate: { exits += 1 })
        idle.connectionOpened()
        idle.connectionClosed()
        idle.connectionOpened()
        clock.fire()
        XCTAssertEqual(trims, 0)
        XCTAssertEqual(exits, 0)
    }

    func testOnlyTheLastOfSeveralConnectionsArmsTheDeadlines() {
        let clock = Clock()
        let idle = MediaDecodeIdleTrim(trimAfter: 5, exitAfter: 45, schedule: clock.schedule, trim: {}, terminate: {})
        idle.connectionOpened(); idle.connectionOpened()
        idle.connectionClosed()
        XCTAssertTrue(clock.scheduled.isEmpty)
        idle.connectionClosed()
        XCTAssertEqual(clock.scheduled.count, 2)
    }

    func testAStaleDeadlineDoesNothingAfterReopen() {
        let clock = Clock()
        var exits = 0
        let idle = MediaDecodeIdleTrim(trimAfter: 5, exitAfter: 45, schedule: clock.schedule, trim: {}, terminate: { exits += 1 })
        idle.connectionOpened()
        idle.connectionClosed()
        let stale = clock.scheduled.map(\.work)
        idle.connectionOpened()
        stale.forEach { $0.perform() }   // even if a cancelled item still ran, the token check stops it
        XCTAssertEqual(exits, 0)
    }
}
