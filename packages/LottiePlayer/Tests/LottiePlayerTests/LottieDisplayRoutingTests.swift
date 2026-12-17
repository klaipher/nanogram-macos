import XCTest
import AppKit
import SwiftSignalKit
import LoomNative
@testable import LottiePlayer

final class LottieDisplayRoutingTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        SharedDisplayLinkDriver.shared.useTimerSource(true)
    }

    override func tearDown() {
        for window in windows {
            window.close()
        }
        windows = []
        SharedDisplayLinkDriver.shared.useTimerSource(false)
        super.tearDown()
    }

    private func makeWindow(on screen: NSScreen? = nil) throws -> NSWindow {
        let target = try XCTUnwrap(screen ?? NSScreen.screens.first)
        let window = NSWindow(contentRect: NSRect(x: target.frame.minX + 40, y: target.frame.minY + 40, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false, screen: target)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    func testViewReportsTheDisplayOfItsRealWindowAndNilOutsideAWindow() throws {
        let view = LottiePlayerView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        XCTAssertNil(DisplayLinkTarget.hosting(view))
        let window = try makeWindow()
        window.contentView?.addSubview(view)
        let screen = try XCTUnwrap(window.screen)
        XCTAssertEqual(DisplayLinkTarget.hosting(view)?.id, DisplayLinkTarget(screen: screen).id)
        XCTAssertEqual(DisplayLinkTarget.display(DisplayLinkTarget(screen: screen).id)?.screen, screen)
    }

    func testLoopsAreSeparatePerDisplayAndSharedWithinOne() throws {
        let loops = RenderFpsLoops()
        let queue = Queue()
        let first = RenderFpsToken(duration: 1.0 / 60.0, queue: queue, display: 1, index: loops.getIndex())
        let second = RenderFpsToken(duration: 1.0 / 60.0, queue: queue, display: 1, index: loops.getIndex())
        let other = RenderFpsToken(duration: 1.0 / 60.0, queue: queue, display: 2, index: loops.getIndex())
        let unbound = RenderFpsToken(duration: 1.0 / 60.0, queue: queue, display: nil, index: loops.getIndex())
        loops.add(token: first, callback: {})
        loops.add(token: second, callback: {})
        XCTAssertEqual(loops.loopCount, 1)
        loops.add(token: other, callback: {})
        loops.add(token: unbound, callback: {})
        XCTAssertEqual(loops.loopCount, 3)
        loops.remove(token: first)
        loops.remove(token: second)
        XCTAssertEqual(loops.loopCount, 2, "the display's loop goes away with its last token")
        loops.remove(token: other)
        loops.remove(token: unbound)
        XCTAssertEqual(loops.loopCount, 0)
    }

    func testTokenMovesToTheLoopOfTheNewDisplayAndKeepsTicking() throws {
        let loops = RenderFpsLoops()
        let queue = Queue()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = DisplayLinkTarget(screen: screen).id
        let ticks = Atomic<Int>(value: 0)
        let callback: () -> Void = { _ = ticks.modify { $0 + 1 } }
        var token = RenderFpsToken(duration: 1.0 / 60.0, queue: queue, display: 0xFFFF, index: loops.getIndex())
        loops.add(token: token, callback: callback)
        XCTAssertEqual(loops.loopCount, 1)
        // Window moved: the token leaves the (unknown) display's loop and joins the real one.
        loops.remove(token: token)
        token = RenderFpsToken(duration: 1.0 / 60.0, queue: queue, display: id, index: loops.getIndex())
        loops.add(token: token, callback: callback)
        XCTAssertEqual(loops.loopCount, 1)
        let deadline = Date().addingTimeInterval(3)
        while ticks.with({ $0 }) < 10 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertGreaterThanOrEqual(ticks.with { $0 }, 10, "the loop bound to a real display ticks")
        loops.remove(token: token)
        XCTAssertEqual(loops.loopCount, 0)
    }

    func testTokensDifferingOnlyInDisplayAreNotValueEqual() {
        let queue = Queue()
        let a = RenderFpsToken.LoopToken(duration: 0.016, queue: queue, display: 1)
        XCTAssertFalse(a.isValueEqual(to: RenderFpsToken.LoopToken(duration: 0.016, queue: queue, display: 2)))
        XCTAssertFalse(a.isValueEqual(to: RenderFpsToken.LoopToken(duration: 0.016, queue: queue, display: nil)))
        XCTAssertTrue(a.isValueEqual(to: RenderFpsToken.LoopToken(duration: 0.016, queue: queue, display: 1)))
    }

    func testRealWindowScreenChangeNotificationReachesTheView() throws {
        let window = try makeWindow()
        let view = LottiePlayerView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        window.contentView?.addSubview(view)
        view.viewDidMoveToWindow()
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNotNil(DisplayLinkTarget.hosting(view))
    }
}
