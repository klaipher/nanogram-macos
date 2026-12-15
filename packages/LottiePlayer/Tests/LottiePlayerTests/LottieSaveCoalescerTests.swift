import XCTest
@testable import LottiePlayer

final class LottieSaveCoalescerTests: XCTestCase {
    func testFirstRequestSavesNow() {
        var c = LottieSaveCoalescer()
        XCTAssertEqual(c.request(now: 100, force: false), .saveNow)
    }

    func testRepeatedEvictionsInsideWindowScheduleOnce() {
        var c = LottieSaveCoalescer()
        c.didSave(now: 100)
        XCTAssertEqual(c.request(now: 101, force: false), .saveAfter(4))
        XCTAssertEqual(c.request(now: 102, force: false), .skip)
        XCTAssertEqual(c.request(now: 103, force: false), .skip)
        c.didSave(now: 105)
        XCTAssertEqual(c.request(now: 106, force: false), .saveAfter(4))
    }

    func testWindowElapsedSavesNow() {
        var c = LottieSaveCoalescer()
        c.didSave(now: 100)
        XCTAssertEqual(c.request(now: 105, force: false), .saveNow)
    }

    func testForceAlwaysSavesNow() {
        var c = LottieSaveCoalescer()
        c.didSave(now: 100)
        XCTAssertEqual(c.request(now: 100.5, force: true), .saveNow)
    }
}
