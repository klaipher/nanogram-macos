import XCTest
@testable import CallVideoLayer

final class CallFrameSlotTests: XCTestCase {
    func testLatestWinsWhileConsumerWaits() {
        let slot = CallFrameSlot<Int>()
        var scheduled = 0
        for value in 0 ..< 120 {
            if slot.offer(value) { scheduled += 1 }
        }
        XCTAssertEqual(scheduled, 1)
        XCTAssertEqual(slot.take(), 119)
        XCTAssertNil(slot.take())
        XCTAssertTrue(slot.offer(120))
        XCTAssertEqual(slot.take(), 120)
    }

    func testReplacementReleasesSupersededBuffer() {
        final class Frame {}
        let slot = CallFrameSlot<Frame>()
        weak var held: Frame?
        do {
            let frame = Frame()
            held = frame
            XCTAssertTrue(slot.offer(frame))
        }
        XCTAssertNotNil(held)
        XCTAssertFalse(slot.offer(Frame()))
        XCTAssertNil(held)
        XCTAssertNotNil(slot.take())
    }
}
