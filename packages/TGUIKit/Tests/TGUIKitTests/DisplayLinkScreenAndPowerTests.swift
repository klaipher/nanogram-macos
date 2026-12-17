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

    func testReducedPlanHalvesTheRateButNeverStops() {
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], screenMaximum: 60, reduced: true).preferred, 30)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.max], screenMaximum: 120, reduced: true).preferred, 60)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(60)], screenMaximum: 120, reduced: true).preferred, 30)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(30)], screenMaximum: 60, reduced: true).preferred, 15)
        XCTAssertEqual(DisplayLinkRatePlan.make(requested: [.fps(1)], screenMaximum: 60, reduced: true).preferred, 1)
        XCTAssertGreaterThanOrEqual(DisplayLinkRatePlan.make(requested: [], screenMaximum: 60, reduced: true).preferred, 1)
    }

    func testReducedRateKeepsFrameDurationHonestAndHalvesCallbacks() {
        let source = FakeDisplayLinkSource(maximumFramesPerSecond: 60)
        let driver = makeDriver([source])
        var maxDurations: [CGFloat] = []
        var thirtyDurations: [CGFloat] = []
        let links = [
            driver.add(framesPerSecond: .max, { maxDurations.append($0) }),
            driver.add(framesPerSecond: .fps(30), { thirtyDurations.append($0) })
        ]
        XCTAssertEqual(source.run(seconds: 1), 60)
        XCTAssertEqual(thirtyDurations.count, 30)
        driver.isRateReduced = true
        XCTAssertEqual(source.plan?.preferred, 30)
        maxDurations.removeAll()
        thirtyDurations.removeAll()
        XCTAssertEqual(source.run(seconds: 2), 60)
        XCTAssertEqual(maxDurations.count, 60)
        XCTAssertEqual(Double(maxDurations[30]), 1.0 / 30.0, accuracy: 1e-6)
        XCTAssertEqual(Double(thirtyDurations.count), 30, accuracy: 1)
        XCTAssertEqual(Double(thirtyDurations[10]), 1.0 / 15.0, accuracy: 1e-6)
        driver.isRateReduced = false
        XCTAssertEqual(source.plan?.preferred, 60)
        XCTAssertFalse(source.isPaused)
        withExtendedLifetime(links) {}
    }

    func testPowerNotificationsToggleTheReducedRate() {
        let source = FakeDisplayLinkSource(maximumFramesPerSecond: 120)
        let driver = makeDriver([source])
        let link = driver.add(framesPerSecond: .max, { _ in })
        let center = NotificationCenter()
        var constrained = false
        driver.observePowerState(center: center, reading: { constrained })
        XCTAssertEqual(source.plan?.preferred, 120)
        constrained = true
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        let reduced = expectation(description: "reduced")
        DispatchQueue.main.async {
            reduced.fulfill()
        }
        wait(for: [reduced], timeout: 2)
        XCTAssertTrue(driver.isRateReduced)
        XCTAssertEqual(source.plan?.preferred, 60)
        constrained = false
        center.post(name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        let restored = expectation(description: "restored")
        DispatchQueue.main.async {
            restored.fulfill()
        }
        wait(for: [restored], timeout: 2)
        XCTAssertEqual(source.plan?.preferred, 120)
        withExtendedLifetime(link) {}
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

final class RenderingVisibilityTests: XCTestCase {
    private func state(onScreen: Bool = true, miniaturized: Bool = false, occlusion: Bool = true, level: Int = 0, area: Bool = true) -> RenderingWindowState {
        return RenderingWindowState(isOnScreen: onScreen, isMiniaturized: miniaturized, isOcclusionVisible: occlusion, levelRawValue: level, hasContentArea: area)
    }

    func testStatusItemKeepsTheAppVisibleButCoveredWindowsStopRendering() {
        let statusItemWindow = state(level: NSWindow.Level.statusBar.rawValue)
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state(occlusion: false), statusItemWindow]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state(miniaturized: true, occlusion: true), statusItemWindow]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state(onScreen: false)]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: []))
    }

    func testAnyShownWindowKeepsRendering() {
        XCTAssertTrue(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state(occlusion: false), state()]))
        XCTAssertTrue(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: true, windows: [state(level: 3)]))
    }

    func testHiddenAppOrOccludedAppStopsRendering() {
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: true, isAppOcclusionVisible: true, windows: [state()]))
        XCTAssertFalse(RenderingVisibility.isVisible(isAppHidden: false, isAppOcclusionVisible: false, windows: [state()]))
    }

    func testMonitorReportsWindowAndAppChanges() {
        let center = NotificationCenter()
        var calls = 0
        let monitor = RenderingVisibilityMonitor(center: center, onChange: { calls += 1 })
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.post(name: NSWindow.didMiniaturizeNotification, object: nil)
        center.post(name: NSWindow.didDeminiaturizeNotification, object: nil)
        center.post(name: NSApplication.didHideNotification, object: nil)
        center.post(name: NSApplication.didUnhideNotification, object: nil)
        XCTAssertEqual(calls, 5)
        center.post(name: NSWindow.willCloseNotification, object: nil)
        let closed = expectation(description: "closed")
        DispatchQueue.main.async {
            closed.fulfill()
        }
        wait(for: [closed], timeout: 2)
        XCTAssertEqual(calls, 6)
        withExtendedLifetime(monitor) {}
    }
}
