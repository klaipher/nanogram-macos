import XCTest
@testable import ApiCredentials

final class ApiMemoizedValueTests: XCTestCase {
    func testComputesOnceAfterSuccess() {
        let memo = ApiMemoizedValue<Int>()
        var calls = 0
        XCTAssertEqual(memo.value { calls += 1; return 7 }, 7)
        XCTAssertEqual(memo.value { calls += 1; return 8 }, 7)
        XCTAssertEqual(calls, 1)
    }

    func testNilIsRetried() {
        let memo = ApiMemoizedValue<Int>()
        var calls = 0
        XCTAssertNil(memo.value { calls += 1; return nil })
        XCTAssertEqual(memo.value { calls += 1; return 3 }, 3)
        XCTAssertEqual(calls, 2)
    }

    func testConcurrentAccessComputesOnce() {
        let memo = ApiMemoizedValue<Int>()
        let lock = NSLock()
        var calls = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            _ = memo.value { lock.lock(); calls += 1; lock.unlock(); return 1 }
        }
        XCTAssertEqual(calls, 1)
    }
}
