import XCTest
import LoomNative
@testable import InputView

final class ValueIdentityTests: XCTestCase {
    func testSameLabelWithAnotherValueIsDifferent() {
        let first = DatePickerOption(name: "01", value: 1)
        XCTAssertTrue(first.isValueEqual(to: DatePickerOption(name: "01", value: 1)))
        XCTAssertFalse(first.isValueEqual(to: DatePickerOption(name: "01", value: 2)))
    }

    func testAnimatedEmojiRequiresTheWholeRange() {
        let state = ChatTextInputState(inputText: "xx", selectionRange: 2 ..< 2, attributes: [
            .animated(0 ..< 2, "id", 1, nil, nil)
        ])
        XCTAssertTrue(state.isAnimatedEmoji(at: NSRange(location: 0, length: 2)))
        XCTAssertFalse(state.isAnimatedEmoji(at: NSRange(location: 0, length: 1)))
        XCTAssertFalse(state.isAnimatedEmoji(at: NSRange(location: 1, length: 1)))
    }
}
