import Foundation
import NanogramDebug
import SwiftSignalKit
import TelegramCore
import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedConfigurationTests: XCTestCase {
    private func makeSettings(register: Bool = true) -> NanogramDebugSettings {
        let suite = "NewsFeedConfigurationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let settings = NanogramDebugSettings(defaults: defaults)
        if register {
            settings.register(newsFeedSwitchOption)
        }
        return settings
    }

    func testTheSwitchIsOnByDefault() {
        let settings = self.makeSettings()
        XCTAssertTrue(isNewsFeedSwitchOn(settings: settings))
        XCTAssertEqual(newsFeedSwitchOption.title, "News")
        XCTAssertTrue(newsFeedSwitchOption.isUserFacing)
    }

    func testBeforeTheOptionIsRegisteredNewsStaysOn() {
        XCTAssertTrue(isNewsFeedSwitchOn(settings: self.makeSettings(register: false)))
    }

    func testSwitchingNewsOffTurnsTheGateOff() {
        let settings = self.makeSettings()
        settings.set(newsFeedSwitchOptionId, bool: false)
        XCTAssertFalse(isNewsFeedSwitchOn(settings: settings))
        XCTAssertFalse(isNewsFeedEnabled(isSwitchedOn: isNewsFeedSwitchOn(settings: settings), apiIsAvailable: true))
        settings.set(newsFeedSwitchOptionId, bool: true)
        XCTAssertTrue(isNewsFeedEnabled(isSwitchedOn: isNewsFeedSwitchOn(settings: settings), apiIsAvailable: true))
    }

    func testTheGateNeverReadsTheServerOrPremium() {
        XCTAssertTrue(isNewsFeedEnabled(isSwitchedOn: true, apiIsAvailable: true))
        XCTAssertEqual(newsFeedAvailability(isSwitchedOn: true, apiIsAvailable: true), .available)
        XCTAssertEqual(newsFeedAvailability(isSwitchedOn: false, apiIsAvailable: true), .unavailable)
    }

    func testTheGateRequiresTheFeedAPI() {
        XCTAssertFalse(isNewsFeedEnabled(isSwitchedOn: true, apiIsAvailable: false))
        XCTAssertEqual(isNewsFeedEnabled(isSwitchedOn: true), newsFeedApiIsAvailable)
    }

    func testNoAccessNeverStartsTheFeeds() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.beginPreload(fallback: { true }))
        XCTAssertEqual(gate.update(false, forYouFailed: true, addedFailed: true), [])
        XCTAssertFalse(gate.didPreload)
    }

    func testUntilTheLiveValueThePreloadFollowsTheFallback() {
        var refused = NewsFeedAccessGate()
        XCTAssertFalse(refused.beginPreload(fallback: { false }))
        XCTAssertFalse(refused.didPreload)
        var allowed = NewsFeedAccessGate()
        XCTAssertTrue(allowed.beginPreload(fallback: { true }))
        XCTAssertFalse(allowed.beginPreload(fallback: { true }))
        XCTAssertEqual(allowed.update(true, forYouFailed: false, addedFailed: false), [])
    }

    func testTheFirstGrantWaitsForTheHostsPreload() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.didPreload)
        XCTAssertTrue(gate.beginPreload(fallback: { false }))
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.beginPreload(fallback: { true }))
    }

    func testAGrantAfterTheHostsPreloadStartsTheFeedsOnce() {
        var gate = NewsFeedAccessGate()
        XCTAssertFalse(gate.beginPreload(fallback: { false }))
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: true), [.preload])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: true), [])
        var unknown = NewsFeedAccessGate()
        XCTAssertFalse(unknown.beginPreload(fallback: { false }))
        XCTAssertEqual(unknown.update(true, forYouFailed: false, addedFailed: false), [.preload])
    }

    func testALossBeforeTheHostsPreloadKeepsTheFeedsOff() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.beginPreload(fallback: { true }))
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [.preload])
    }

    func testARegainRetriesEachFailedFeedOnce() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertTrue(gate.beginPreload(fallback: { false }))
        XCTAssertEqual(gate.update(false, forYouFailed: true, addedFailed: true), [])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: false), [.retryForYou])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: true), [])
        XCTAssertEqual(gate.update(false, forYouFailed: true, addedFailed: true), [])
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: true), [.retryAdded])
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
    }

    func testFlipFlopsNeverRepeatThePreload() {
        var gate = NewsFeedAccessGate()
        XCTAssertFalse(gate.beginPreload(fallback: { false }))
        var actions: [NewsFeedAccessGate.Action] = []
        for isEnabled in [true, false, true, false, true, false, true] {
            actions += gate.update(isEnabled, forYouFailed: true, addedFailed: false)
        }
        XCTAssertEqual(actions, [.preload, .retryForYou, .retryForYou, .retryForYou])
    }
}
