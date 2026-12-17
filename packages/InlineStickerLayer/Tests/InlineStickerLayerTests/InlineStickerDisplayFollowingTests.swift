import XCTest
import AppKit
import LoomNative
@testable import InlineStickerLayer

final class InlineStickerDisplayFollowingTests: XCTestCase {
    func testDisplayWithTheMostLayersWinsThenTheKeyWindowThenTheLowestId() {
        XCTAssertNil(InlineStickerDisplayChoice.choose([], keyWindowDisplay: 3))
        XCTAssertEqual(InlineStickerDisplayChoice.choose([2], keyWindowDisplay: nil), 2)
        XCTAssertEqual(InlineStickerDisplayChoice.choose([2, 5, 5], keyWindowDisplay: 2), 5, "most layers beats the key window")
        XCTAssertEqual(InlineStickerDisplayChoice.choose([2, 5], keyWindowDisplay: 5), 5, "a tie goes to the key window's display")
        XCTAssertEqual(InlineStickerDisplayChoice.choose([5, 2], keyWindowDisplay: 9), 2, "a tie without the key window goes to the lowest id")
        XCTAssertEqual(InlineStickerDisplayChoice.choose([5, 2], keyWindowDisplay: nil), 2)
    }

    private func spin(_ seconds: TimeInterval = 0.1) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Real window, real layers: an emoji layer placed straight into a view's layer tree (no InlineStickerView) finds
    /// the window's display, follows the window's screen change, and stops when it leaves the window.
    func testLayerInsideAViewTreeFollowsItsWindow() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = NSRect(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40, width: 200, height: 120)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        window.contentView = content
        let text = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        text.wantsLayer = true
        let emoji = CALayer()
        defer {
            window.close()
        }
        var changes = 0
        let follower = LayerScreenFollower(layer: emoji, view: { nil }, changed: { changes += 1 })
        follower.refresh()
        XCTAssertNil(follower.window)
        XCTAssertNil(follower.display, "no window yet: nothing to report")
        content.addSubview(text)
        text.layer?.addSublayer(emoji)
        follower.refresh()
        XCTAssertTrue(follower.window === window)
        let expected = try XCTUnwrap(window.screen)
        XCTAssertEqual(follower.display, DisplayLinkTarget(screen: expected).id)
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
        spin()
        XCTAssertEqual(changes, 1, "the window's screen change reaches the layer")
        emoji.removeFromSuperlayer()
        follower.refresh()
        XCTAssertNil(follower.display, "outside the window it reports nothing")
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
        spin()
        XCTAssertEqual(changes, 1, "a layer that left its window no longer listens to it")
    }
}
