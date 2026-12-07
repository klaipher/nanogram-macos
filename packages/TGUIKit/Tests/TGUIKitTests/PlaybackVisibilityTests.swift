import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

private final class PlaybackCountingTarget: NSObject {
    var calls = 0
    @objc func update() {
        calls += 1
    }
}

final class PlaybackVisibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    func testPlaybackNeedsAKeyVisibleWindowAndAShownApp() {
        XCTAssertTrue(PlaybackVisibility.isVisible(isKeyWindow: true, isWindowVisible: true, isAppHidden: false))
        XCTAssertFalse(PlaybackVisibility.isVisible(isKeyWindow: false, isWindowVisible: true, isAppHidden: false))
        XCTAssertFalse(PlaybackVisibility.isVisible(isKeyWindow: true, isWindowVisible: false, isAppHidden: false))
        XCTAssertFalse(PlaybackVisibility.isVisible(isKeyWindow: true, isWindowVisible: true, isAppHidden: true))
    }

    func testAViewWithoutAWindowIsNotPlaybackVisible() {
        XCTAssertFalse(NSView(frame: NSMakeRect(0, 0, 10, 10)).isPlaybackVisible)
    }

    func testObserversReevaluateOnOcclusionAndHideChanges() {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 300, 300), styleMask: [.titled], backing: .buffered, defer: true)
        let root = NSView(frame: NSMakeRect(0, 0, 300, 300))
        window.contentView = root
        let observed = NSView(frame: NSMakeRect(0, 0, 20, 20))
        root.addSubview(observed)

        let target = PlaybackCountingTarget()
        let observer = AnimatableContentObserver()
        observer.update(for: observed, target: target, selector: #selector(PlaybackCountingTarget.update))

        var tokenCalls = 0
        let tokenObserver = AnimatableContentTokenObserver()
        tokenObserver.update(for: observed, handler: { _ in tokenCalls += 1 })

        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertEqual(target.calls, 1)
        XCTAssertEqual(tokenCalls, 1)
        NotificationCenter.default.post(name: NSApplication.didHideNotification, object: NSApp)
        NotificationCenter.default.post(name: NSApplication.didUnhideNotification, object: NSApp)
        XCTAssertEqual(target.calls, 3)
        XCTAssertEqual(tokenCalls, 3)

        let otherWindow = NSWindow(contentRect: NSMakeRect(0, 0, 100, 100), styleMask: [.titled], backing: .buffered, defer: true)
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: otherWindow)
        XCTAssertEqual(target.calls, 3)
        withExtendedLifetime(observer) {}
        withExtendedLifetime(tokenObserver) {}
    }
}
