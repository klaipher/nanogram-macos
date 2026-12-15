import XCTest
@testable import ChatUI

final class ChatLoomStickyHeaderSignatureTests: XCTestCase {
    private let item = NSObject()

    private func entry(y: CGFloat = 10, revision: Int? = nil, partner: AnyHashable? = nil) -> ChatLoomStickyHeaderSignature.Entry {
        .init(primary: true, id: 1, item: ObjectIdentifier(item), y: y, height: 30, partner: partner, revision: revision, visibleOnTop: true)
    }

    private func signature(_ entries: [ChatLoomStickyHeaderSignature.Entry], width: CGFloat = 400, flashing: Bool = false) -> ChatLoomStickyHeaderSignature {
        .init(width: width, flashing: flashing, followsRows: false, entries: entries)
    }

    func testIdenticalLayoutsAreEqual() {
        XCTAssertEqual(signature([entry()]), signature([entry()]))
    }

    func testAnyVisibleChangeBreaksEquality() {
        let base = signature([entry()])
        XCTAssertNotEqual(base, signature([entry(y: 10.5)]))
        XCTAssertNotEqual(base, signature([entry(revision: 2)]))
        XCTAssertNotEqual(base, signature([entry(partner: 7)]))
        XCTAssertNotEqual(base, signature([entry()], width: 401))
        XCTAssertNotEqual(base, signature([entry()], flashing: true))
        XCTAssertNotEqual(base, signature([]))
    }
}

/// The skip decision of `ChatLoomHistoryStickyHeaders.layout`, replayed as the host drives it (r1215 S-01 review).
final class ChatLoomStickyHeaderSkipGateTests: XCTestCase {
    private let item = NSObject()

    private func signature(flashing: Bool = true) -> ChatLoomStickyHeaderSignature {
        .init(width: 400, flashing: flashing, followsRows: false,
              entries: [.init(primary: true, id: 1, item: ObjectIdentifier(item), y: 8, height: 30, partner: nil, revision: nil, visibleOnTop: true)])
    }

    func testUnchangedStepSkips() {
        var gate = ChatLoomStickyHeaderSkipGate()
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        XCTAssertTrue(gate.canSkip(signature(), gliding: false, mountedCount: 1))
    }

    func testMountedCountMismatchNeverSkips() {
        var gate = ChatLoomStickyHeaderSkipGate()
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 2))
    }

    /// The flash ends and hides the pinned header; the next scroll step has the same signature as the last full pass
    /// (flashing true again) and must run the loop so the header is shown.
    func testScrollAfterEndFlashRunsTheLoop() {
        var gate = ChatLoomStickyHeaderSkipGate()
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        XCTAssertTrue(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        gate.invalidate() // endFlash()
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        XCTAssertTrue(gate.canSkip(signature(), gliding: false, mountedCount: 1))
    }

    /// A glide pass installs keyframe animations; the pass after an interrupted glide (no path) has the same signature
    /// and must run the loop to remove them.
    func testPassAfterInterruptedGlideRunsTheLoop() {
        var gate = ChatLoomStickyHeaderSkipGate()
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        XCTAssertFalse(gate.canSkip(signature(), gliding: true, mountedCount: 1))
        XCTAssertFalse(gate.canSkip(signature(), gliding: true, mountedCount: 1))
        XCTAssertFalse(gate.canSkip(signature(), gliding: false, mountedCount: 1))
        XCTAssertTrue(gate.canSkip(signature(), gliding: false, mountedCount: 1))
    }
}
