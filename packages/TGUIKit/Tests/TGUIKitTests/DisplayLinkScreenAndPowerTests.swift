import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class DisplayLinkScreenAndPowerTests: XCTestCase {
    private func makeDriver(_ sources: [FakeDisplayLinkSource]) -> SharedDisplayLinkDriver {
        var remaining = sources
        return SharedDisplayLinkDriver(makeSource: {
            return remaining.isEmpty ? nil : remaining.removeFirst()
        })
    }

    func testPowerPolicyReducesOnLowPowerModeAndSeriousThermalState() {
        XCTAssertFalse(DisplayLinkPowerPolicy.reducesRate(isLowPowerModeEnabled: false, thermalState: .nominal))
        XCTAssertFalse(DisplayLinkPowerPolicy.reducesRate(isLowPowerModeEnabled: false, thermalState: .fair))
        XCTAssertTrue(DisplayLinkPowerPolicy.reducesRate(isLowPowerModeEnabled: true, thermalState: .nominal))
        XCTAssertTrue(DisplayLinkPowerPolicy.reducesRate(isLowPowerModeEnabled: false, thermalState: .serious))
        XCTAssertTrue(DisplayLinkPowerPolicy.reducesRate(isLowPowerModeEnabled: false, thermalState: .critical))
    }

    func testReducedPlanHalvesUIClocksAndNotContentClocks() {
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], screenMaximum: 60, reduced: true).preferred, 30)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], screenMaximum: 120, reduced: true).preferred, 60)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], screenMaximum: 1, reduced: true).preferred, 1)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(60)], screenMaximum: 120, reduced: true).preferred, 30)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(30)], screenMaximum: 60, reduced: true).preferred, 15)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(1)], screenMaximum: 60, reduced: true).preferred, 1)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(30), .max], screenMaximum: 120, reduced: true).preferred, 60)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(120)], screenMaximum: 60, reduced: true).preferred, 60)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [], screenMaximum: 60, reduced: true).preferred, 30)
        XCTAssertGreaterThanOrEqual(DisplayLinkRatePlan.make(requested: [], screenMaximum: 1, reduced: true).preferred, 1)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [], content: [.fps(60)], screenMaximum: 120, reduced: true).preferred, 60)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [], content: [.fps(30)], screenMaximum: 60, reduced: true).preferred, 30)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], content: [.fps(60)], screenMaximum: 120, reduced: true).preferred, 60)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], content: [.fps(24)], screenMaximum: 120, reduced: false).preferred, 120)
    }

    /// Fake display link (deterministic frame times): a content clock keeps its rate and frame duration when the
    /// power policy reduces, a `.max` UI client runs at half the screen rate with the true frame duration.
    func testReducedRateSlowsUIAnimationsButNotContentClocks() {
        let source = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([source])
        var maxDurations: [CGFloat] = []
        var contentDurations: [CGFloat] = []
        let links = [
            driver.add(framesPerSecond: .max, { maxDurations.append($0) }),
            driver.add(framesPerSecond: .fps(30), isContent: true, { contentDurations.append($0) })
        ]
        XCTAssertEqual(source.run(seconds: 1), 60)
        XCTAssertEqual(contentDurations.count, 30)
        driver.isRateReduced = true
        XCTAssertEqual(source.plan?.preferred, 30)
        maxDurations.removeAll()
        contentDurations.removeAll()
        XCTAssertEqual(source.run(seconds: 2), 60)
        XCTAssertEqual(maxDurations.count, 60)
        XCTAssertEqual(Double(maxDurations[30]), 1.0 / 30.0, accuracy: 1e-6)
        XCTAssertEqual(Double(contentDurations.count), 60, accuracy: 1)
        XCTAssertEqual(Double(contentDurations[10]), 1.0 / 30.0, accuracy: 1e-6)
        driver.isRateReduced = false
        XCTAssertEqual(source.plan?.preferred, 60)
        XCTAssertFalse(source.isPaused)
        withExtendedLifetime(links) {}
    }

    /// Fake display link at the screen's 60 Hz with a content clock keeping the display at 60: under reduced power a
    /// `.max` client and a default `.fps(60)` client (what `ConstantDisplayLinkAnimator` asks for) tick at half the
    /// rate, with the half-rate frame duration (time-based animations keep their real-time speed); the content clock
    /// at 60 is untouched.
    func testReducedPowerHalvesMaxAndDefaultClientsOnAFullRateDisplay() {
        let source = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([source])
        var maxDurations: [CGFloat] = []
        var defaultDurations: [CGFloat] = []
        var contentDurations: [CGFloat] = []
        let links = [
            driver.add(framesPerSecond: .max, { maxDurations.append($0) }),
            driver.add({ defaultDurations.append($0) }),
            driver.add(framesPerSecond: .fps(60), isContent: true, { contentDurations.append($0) })
        ]
        XCTAssertEqual(source.run(seconds: 1), 60)
        XCTAssertEqual(maxDurations.count, 60)
        XCTAssertEqual(defaultDurations.count, 60)
        driver.isRateReduced = true
        XCTAssertEqual(source.plan?.preferred, 60)
        maxDurations.removeAll()
        defaultDurations.removeAll()
        contentDurations.removeAll()
        XCTAssertEqual(source.run(seconds: 2), 120)
        XCTAssertEqual(Double(maxDurations.count), 60, accuracy: 2)
        XCTAssertEqual(Double(defaultDurations.count), 60, accuracy: 2)
        XCTAssertEqual(contentDurations.count, 120)
        XCTAssertEqual(Double(maxDurations[10]), 1.0 / 30.0, accuracy: 1e-6)
        XCTAssertEqual(Double(defaultDurations[10]), 1.0 / 30.0, accuracy: 1e-6)
        XCTAssertEqual(Double(contentDurations[10]), 1.0 / 60.0, accuracy: 1e-6)
        driver.isRateReduced = false
        maxDurations.removeAll()
        XCTAssertEqual(source.run(seconds: 1), 60)
        XCTAssertEqual(maxDurations.count, 60)
        withExtendedLifetime(links) {}
    }

    /// The real `ConstantDisplayLinkAnimator` on the real shared driver (timer-driven source): the default animator is a
    /// UI clock and halves under reduced power, an `isContent` animator keeps its rate.
    func testConstantDisplayLinkAnimatorHalvesUnderReducedPowerUnlessContent() {
        let driver = SharedDisplayLinkDriver.shared
        driver.useTimerSource(true)
        defer {
            driver.isRateReduced = false
            driver.useTimerSource(false)
        }
        var uiTicks = 0
        var contentTicks = 0
        let ui = ConstantDisplayLinkAnimator(update: { uiTicks += 1 })
        let content = ConstantDisplayLinkAnimator(update: { contentTicks += 1 }, fps: 60, isContent: true)
        ui.isPaused = false
        content.isPaused = false
        func count(_ seconds: Double) -> (Int, Int) {
            uiTicks = 0
            contentTicks = 0
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            return (uiTicks, contentTicks)
        }
        let normal = count(1)
        XCTAssertEqual(Double(normal.0), 60, accuracy: 12)
        XCTAssertEqual(Double(normal.1), 60, accuracy: 12)
        driver.isRateReduced = true
        let reduced = count(1)
        XCTAssertEqual(Double(reduced.0), 30, accuracy: 8)
        XCTAssertEqual(Double(reduced.1), 60, accuracy: 12)
        ui.isPaused = true
        content.isPaused = true
    }

    func testContentClockAtItsOwnRateIsNotSlowedUnderReduction() {
        let source = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([source])
        var content: [CGFloat] = []
        let link = driver.add(framesPerSecond: .fps(30), isContent: true, { content.append($0) })
        driver.isRateReduced = true
        XCTAssertEqual(source.plan?.preferred, 30)
        XCTAssertEqual(source.run(seconds: 2), 60)
        XCTAssertEqual(content.count, 60)
        XCTAssertEqual(Double(content[5]), 1.0 / 30.0, accuracy: 1e-6)
        withExtendedLifetime(link) {}
    }

    /// Real ProcessInfo notification names posted through a real NotificationCenter. Only the reading of the system
    /// state is injected, since a test cannot switch Low Power Mode or heat the machine.
    func testPowerNotificationsToggleTheReducedRate() {
        let source = FakeDisplayLinkSource(maximumFramesPerSecond: 120)
        let driver = makeDriver([source])
        let link = driver.add(framesPerSecond: .max, { _ in })
        let center = NotificationCenter()
        var constrained = false
        driver.observePowerState(center: center, reading: { constrained })
        XCTAssertEqual(source.plan?.preferred, 120)
        constrained = true
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo)
        let reduced = expectation(description: "reduced")
        DispatchQueue.main.async {
            reduced.fulfill()
        }
        wait(for: [reduced], timeout: 2)
        XCTAssertTrue(driver.isRateReduced)
        XCTAssertEqual(source.plan?.preferred, 60)
        constrained = false
        for name in DisplayLinkPowerPolicy.notificationNames {
            center.post(name: name, object: ProcessInfo.processInfo)
        }
        let restored = expectation(description: "restored")
        DispatchQueue.main.async {
            restored.fulfill()
        }
        wait(for: [restored], timeout: 2)
        XCTAssertFalse(driver.isRateReduced)
        XCTAssertEqual(source.plan?.preferred, 120)
        withExtendedLifetime(link) {}
    }

    func testPowerObservationReportsOnlyChangesToTheReducedState() {
        let center = NotificationCenter()
        var reading = false
        var reports: [Bool] = []
        let observation = DisplayLinkPowerPolicy.observe(center: center, reading: { reading }, { reports.append($0) })
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo)
        XCTAssertEqual(reports, [])
        reading = true
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo)
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo)
        reading = false
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo)
        XCTAssertEqual(reports, [true, false])
        withExtendedLifetime(observation) {}
        XCTAssertEqual(DisplayLinkPowerPolicy.systemReducesRate, DisplayLinkPowerPolicy.reducesRate(isLowPowerModeEnabled: lowPowerModeEnabled, thermalState: ProcessInfo.processInfo.thermalState))
    }

    private var lowPowerModeEnabled: Bool {
        if #available(macOS 12.0, *) {
            return ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        return false
    }

    /// Real CADisplayLink of the main screen: frames arrive at roughly the requested rates, and the link pauses
    /// when the last client goes away. Generous tolerances; skipped while the display sleeps (no vsync then).
    func testRealDisplayLinkDeliversFramesAtTheRequestedRates() throws {
        TGUIKitTestBootstrap.install()
        guard #available(macOS 14.0, *) else {
            throw XCTSkip("NSScreen.displayLink needs macOS 14")
        }
        let screen = try XCTUnwrap(NSScreen.main)
        try XCTSkipIf(CGDisplayIsAsleep(screen.displayLinkDisplayID) != 0, "display is asleep")
        let driver = SharedDisplayLinkDriver(makeSource: makeDefaultSharedDisplayLinkSource)
        var maxTicks = 0
        var thirtyTicks = 0
        var thirtyDurations: [CGFloat] = []
        let target: () -> DisplayLinkTarget? = { DisplayLinkTarget(screen: screen) }
        let links = [
            driver.add(framesPerSecond: .max, target: target, { _ in maxTicks += 1 }),
            driver.add(framesPerSecond: .fps(30), target: target, { thirtyTicks += 1; thirtyDurations.append($0) })
        ]
        XCTAssertEqual(driver.activeDisplays, [screen.displayLinkDisplayID])
        let end = Date().addingTimeInterval(1.0)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        XCTAssertGreaterThan(maxTicks, 20)
        XCTAssertGreaterThan(thirtyTicks, 15)
        XCTAssertLessThan(thirtyTicks, 40)
        XCTAssertLessThan(thirtyTicks, maxTicks + 1)
        XCTAssertGreaterThan(driver.presentedFrames, 20)
        for duration in thirtyDurations {
            XCTAssertEqual(Double(duration), 1.0 / 30.0, accuracy: 1e-9)
        }
        for link in links {
            link.invalidate()
        }
        XCTAssertTrue(driver.activeDisplays.isEmpty)
    }

    func testEachWindowScreenGetsItsOwnClockAtItsOwnRate() {
        let internalDisplay = FakeDisplayLinkSource(maximumFramesPerSecond: 120)
        let externalDisplay = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([internalDisplay, externalDisplay])
        var internalTicks = 0
        var externalTicks = 0
        let internalLink = driver.add(framesPerSecond: .max, target: { DisplayLinkTarget(id: 1, screen: nil) }, { _ in internalTicks += 1 })
        let externalLink = driver.add(framesPerSecond: .max, target: { DisplayLinkTarget(id: 2, screen: nil) }, { _ in externalTicks += 1 })
        XCTAssertEqual(internalDisplay.plan?.preferred, 120)
        XCTAssertEqual(externalDisplay.plan?.preferred, 60)
        XCTAssertEqual(driver.activeDisplays, [1, 2])
        _ = internalDisplay.run(seconds: 1)
        _ = externalDisplay.run(seconds: 1)
        XCTAssertEqual(internalTicks, 120)
        XCTAssertEqual(externalTicks, 60)
        withExtendedLifetime([internalLink, externalLink]) {}
    }

    func testClientMovesToTheNewScreenWhenItsWindowMoves() {
        let first = FakeDisplayLinkSource(maximumFramesPerSecond: 120)
        let second = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([first, second])
        var display: CGDirectDisplayID = 1
        var ticks = 0
        let link = driver.add(framesPerSecond: .max, target: { DisplayLinkTarget(id: display, screen: nil) }, { _ in ticks += 1 })
        XCTAssertFalse(first.isPaused)
        XCTAssertNil(second.plan)
        display = 2
        driver.updateDisplay()
        XCTAssertTrue(first.isPaused)
        XCTAssertFalse(second.isPaused)
        XCTAssertEqual(second.plan?.preferred, 60)
        XCTAssertEqual(first.run(seconds: 0.5), 0)
        XCTAssertEqual(second.run(seconds: 1), 60)
        XCTAssertEqual(ticks, 60)
        withExtendedLifetime(link) {}
    }

    func testDisplayWithoutPlayingContentIsPaused() {
        let first = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let second = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([first, second])
        let a = driver.add(framesPerSecond: .max, target: { DisplayLinkTarget(id: 1, screen: nil) }, { _ in })
        let b = driver.add(framesPerSecond: .max, target: { DisplayLinkTarget(id: 2, screen: nil) }, { _ in })
        b.isPaused = true
        XCTAssertFalse(first.isPaused)
        XCTAssertTrue(second.isPaused)
        b.isPaused = false
        a.invalidate()
        XCTAssertTrue(first.isPaused)
        XCTAssertFalse(second.isPaused)
        withExtendedLifetime(b) {}
    }
}

/// A window class named like the menu-bar status item's, to check the name match without a status item.
private final class NSStatusBarWindowLookalike: NSWindow {
}

final class RenderingVisibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    private var windows: [NSWindow] = []

    override func tearDown() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        super.tearDown()
    }

    private func spin(_ seconds: TimeInterval, until condition: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !condition() {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    /// A real borderless window on the main screen, brought on screen. The window server may keep reporting it occluded
    /// (another app covers the screen, display locked); the tests below assert against the real occlusion state either way.
    private func shownWindow(level: NSWindow.Level, styleMask: NSWindow.StyleMask = [.borderless]) throws -> NSWindow {
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = NSRect(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40, width: 220, height: 160)
        let window = NSWindow(contentRect: frame, styleMask: styleMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = level
        window.backgroundColor = .black
        windows.append(window)
        window.orderFrontRegardless()
        spin(2, until: { window.occlusionState.contains(.visible) })
        return window
    }

    @MainActor func testWindowsAtCallAndFullScreenLevelsKeepRendering() throws {
        for level in [NSWindow.Level.normal, .floating, .statusBar, .popUpMenu, .screenSaver] {
            let window = try shownWindow(level: level)
            let state = RenderingWindowState(window)
            XCTAssertTrue(state.isOnScreen, "level \(level.rawValue)")
            XCTAssertFalse(state.isStatusItem, "level \(level.rawValue)")
            XCTAssertEqual(state.canShowAnimatedContent, state.isOcclusionVisible, "the level must not matter, level \(level.rawValue)")
            XCTAssertEqual(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state]), state.isOcclusionVisible, "level \(level.rawValue)")
            if window.occlusionState.contains(.visible) {
                XCTAssertTrue(state.canShowAnimatedContent, "level \(level.rawValue)")
            }
        }
    }

    @MainActor func testOrderedOutWindowStopsRenderingAndComesBack() throws {
        let window = try shownWindow(level: .normal)
        window.orderOut(nil)
        XCTAssertFalse(RenderingWindowState(window).isOnScreen)
        XCTAssertFalse(RenderingWindowState(window).canShowAnimatedContent)
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [RenderingWindowState(window)]))
        window.orderFrontRegardless()
        spin(2, until: { window.occlusionState.contains(.visible) })
        XCTAssertTrue(RenderingWindowState(window).isOnScreen)
        XCTAssertEqual(RenderingWindowState(window).canShowAnimatedContent, window.occlusionState.contains(.visible))
    }

    @MainActor func testMiniaturizedWindowStopsRendering() throws {
        let window = try shownWindow(level: .normal, styleMask: [.titled, .miniaturizable])
        window.miniaturize(nil)
        spin(3, until: { window.isMiniaturized })
        try XCTSkipUnless(window.isMiniaturized, "window could not be miniaturized in this session")
        XCTAssertTrue(RenderingWindowState(window).isMiniaturized)
        XCTAssertFalse(RenderingWindowState(window).canShowAnimatedContent)
        window.deminiaturize(nil)
        spin(3, until: { !window.isMiniaturized })
        XCTAssertFalse(RenderingWindowState(window).isMiniaturized)
    }

    func testOnlyStatusItemWindowsAreExcluded() throws {
        let lookalike = NSStatusBarWindowLookalike(contentRect: NSRect(x: 100, y: 100, width: 40, height: 24), styleMask: [.borderless], backing: .buffered, defer: false)
        lookalike.isReleasedWhenClosed = false
        windows.append(lookalike)
        XCTAssertTrue(RenderingWindowState.isStatusItemWindow(lookalike))
        XCTAssertFalse(RenderingWindowState.isStatusItemWindow(NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)))

        let item = NSStatusBar.system.statusItem(withLength: 24)
        defer {
            NSStatusBar.system.removeStatusItem(item)
        }
        item.button?.title = "N"
        spin(1)
        let itemWindow = try XCTUnwrap(item.button?.window, "no status item window")
        XCTAssertTrue(RenderingWindowState.isStatusItemWindow(itemWindow), String(describing: type(of: itemWindow)))
        let status = RenderingWindowState(isOnScreen: true, isMiniaturized: false, isOcclusionVisible: true, isStatusItem: true, hasContentArea: true)
        let covered = RenderingWindowState(isOnScreen: true, isMiniaturized: false, isOcclusionVisible: false, hasContentArea: true)
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [status]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [covered, status]))
    }

    func testHiddenOrOccludedAppStopsRendering() throws {
        let state = RenderingWindowState(isOnScreen: true, isMiniaturized: false, isOcclusionVisible: true, hasContentArea: true)
        XCTAssertTrue(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: true, isAppOcclusionVisible: true, windows: [state]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: false, windows: [state]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: []))
        XCTAssertFalse(RenderingWindowState(isOnScreen: true, isMiniaturized: false, isOcclusionVisible: true, hasContentArea: false).canShowAnimatedContent)
    }

    /// Real window and application notifications on the default center.
    func testMonitorReportsRealWindowChanges() throws {
        var calls = 0
        let monitor = RenderingVisibilityMonitor(onChange: { calls += 1 })
        let window = try shownWindow(level: .normal, styleMask: [.titled, .miniaturizable])
        window.makeKeyAndOrderFront(nil)
        spin(1, until: { calls > 0 })
        let beforeClose = calls
        window.close()
        spin(2, until: { calls > beforeClose })
        XCTAssertGreaterThan(calls, beforeClose, "closing a window must re-evaluate")
        let beforeHide = calls
        NotificationCenter.default.post(name: NSApplication.didHideNotification, object: NSApp)
        XCTAssertEqual(calls, beforeHide + 1)
        withExtendedLifetime(monitor) {}
    }

    func testMonitorForwardsNotificationsFromAnyThread() {
        let center = NotificationCenter()
        var calls = 0
        let monitor = RenderingVisibilityMonitor(center: center, onChange: { calls += 1 })
        let background = expectation(description: "background post delivered on main")
        DispatchQueue.global().async {
            center.post(name: NSApplication.didChangeOcclusionStateNotification, object: nil)
            DispatchQueue.main.async {
                background.fulfill()
            }
        }
        wait(for: [background], timeout: 2)
        spin(0.2)
        XCTAssertEqual(calls, 1)
        withExtendedLifetime(monitor) {}
    }
}

final class DisplayLinkHostingTargetTests: XCTestCase {
    /// Real window and real layer tree: the top layer of a window is not a view's layer (no delegate), yet a sublayer deep
    /// inside a view's layer tree must resolve to that window's screen, and a layer outside any window must not.
    func testDeepSublayerResolvesTheHostingWindowScreen() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = NSRect(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40, width: 200, height: 120)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        window.contentView = content
        let inner = NSView(frame: NSRect(x: 10, y: 10, width: 100, height: 80))
        inner.wantsLayer = true
        content.addSubview(inner)
        let middle = CALayer()
        let leaf = CALayer()
        inner.layer?.addSublayer(middle)
        middle.addSublayer(leaf)
        defer {
            window.close()
        }
        let expected = try XCTUnwrap(window.screen)
        let target = try XCTUnwrap(DisplayLinkTarget.hosting(leaf))
        XCTAssertEqual(target.id, expected.displayLinkDisplayID)
        XCTAssertEqual(DisplayLinkTarget.hosting(inner.layer)?.id, expected.displayLinkDisplayID)
        XCTAssertNil(DisplayLinkTarget.hosting(CALayer()))
        let detached = NSView(frame: .zero)
        detached.wantsLayer = true
        let loose = CALayer()
        detached.layer?.addSublayer(loose)
        XCTAssertNil(DisplayLinkTarget.hosting(loose))
    }
}
