import XCTest
@testable import InlineStickerLayer

final class InlineStickerPlaybackSlotTests: XCTestCase {
    func testReplacementAndStopRemoveOnlyTheOwnedHandlers() {
        var slot = InlineStickerPlaybackSlot<String>()
        var handlers = ["shared": Set([1, 2, 3]), "other": Set([4])]
        func remove(_ id: Int, _ key: String) {
            XCTAssertEqual(handlers[key]?.remove(id), id)
        }
        slot.replace(with: (1, "shared"), remove: remove)
        slot.replace(with: (2, "shared"), remove: remove)
        XCTAssertEqual(handlers["shared"], Set([2, 3]))
        slot.replace(with: (4, "other"), remove: remove)
        slot.replace(with: nil, remove: remove)
        slot.replace(with: nil, remove: remove)
        XCTAssertEqual(handlers["shared"], Set([3]))
        XCTAssertEqual(handlers["other"], Set<Int>())
    }

    func testDeferredDetachRequiresTheSameRegistrationAndNoWindow() {
        var slot = InlineStickerPlaybackSlot<String>()
        slot.replace(with: (7, "one"), remove: { _, _ in XCTFail() })
        let first = slot.revision
        XCTAssertTrue(slot.shouldDetach(first, hasWindow: false))
        XCTAssertFalse(slot.shouldDetach(first, hasWindow: true))
        slot.replace(with: (8, "one"), remove: { _, _ in })
        XCTAssertFalse(slot.shouldDetach(first, hasWindow: false))
        let second = slot.revision
        slot.replace(with: (8, "two"), remove: { _, _ in })
        XCTAssertFalse(slot.shouldDetach(second, hasWindow: false))
        let third = slot.revision
        slot.replace(with: nil, remove: { _, _ in })
        XCTAssertFalse(slot.shouldDetach(third, hasWindow: false))
        XCTAssertFalse(slot.shouldDetach(slot.revision, hasWindow: false))
    }

    func testReusingTheSameKeyAndIdCannotReviveAStaleDetach() {
        var slot = InlineStickerPlaybackSlot<String>()
        slot.replace(with: (1, "reuse"), remove: { _, _ in })
        let old = slot.revision
        slot.replace(with: nil, remove: { _, _ in })
        slot.replace(with: (1, "reuse"), remove: { _, _ in })
        XCTAssertFalse(slot.shouldDetach(old, hasWindow: false))
        XCTAssertTrue(slot.shouldDetach(slot.revision, hasWindow: false))
    }
}
