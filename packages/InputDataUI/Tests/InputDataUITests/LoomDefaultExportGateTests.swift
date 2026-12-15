import XCTest
@testable import InputDataUI

final class LoomDefaultExportGateTests: XCTestCase {
    func testAnIdExportsOnceAndOffTheCallingThread() {
        let gate = LoomDefaultExportGate(queue: DispatchQueue(label: "gate-test"))
        let ran = expectation(description: "ran")
        let lock = NSLock()
        var runs = 0
        var onMain = true
        for _ in 0 ..< 5 {
            gate.exportOnce(id: "chat") {
                lock.lock()
                runs += 1
                onMain = Thread.isMainThread
                lock.unlock()
                ran.fulfill()
            }
        }
        wait(for: [ran], timeout: 2)
        gate.exportOnce(id: "chat") { XCTFail("second export of the same id") }
        let drained = expectation(description: "drained")
        DispatchQueue(label: "gate-test").async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        lock.lock()
        defer { lock.unlock() }
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(onMain)
    }

    func testDifferentIdsEachExport() {
        let gate = LoomDefaultExportGate(queue: DispatchQueue(label: "gate-test-ids"))
        let both = expectation(description: "both")
        both.expectedFulfillmentCount = 2
        XCTAssertTrue(gate.exportOnce(id: "a") { both.fulfill() })
        XCTAssertTrue(gate.exportOnce(id: "b") { both.fulfill() })
        XCTAssertFalse(gate.exportOnce(id: "a") { XCTFail("repeat") })
        wait(for: [both], timeout: 2)
    }
}
