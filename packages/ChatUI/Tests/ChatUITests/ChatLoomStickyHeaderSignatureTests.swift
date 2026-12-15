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
