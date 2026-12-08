import XCTest
@testable import ChatHistoryModel

final class TranscribeOnServerRuleTests: XCTestCase {
    private func base(_ change: (inout TranscribeOnServerRule.Input) -> Void = { _ in }) -> TranscribeOnServerRule.Input {
        var input = TranscribeOnServerRule.Input(showsButton: true, isSecretChat: false, isCloudMessage: true, isIncoming: true, hasOnDeviceResult: true, isPremium: false, isBoosted: false, trialWeeklyCount: 2, trialRemaining: 2, trialRemainingIsKnown: true, trialCooldownUntil: nil, now: 1_000_000, durationSeconds: 30.0, trialMaxDuration: 300)
        change(&input)
        return input
    }

    private func offer(_ change: (inout TranscribeOnServerRule.Input) -> Void = { _ in }) -> TranscribeOnServerOffer {
        return TranscribeOnServerRule.offer(base(change))
    }

    func testPremiumAndBoostsHaveNoLimit() {
        XCTAssertEqual(offer { $0.isPremium = true; $0.trialWeeklyCount = 0 }, .unlimited)
        XCTAssertEqual(offer { $0.isBoosted = true; $0.trialRemaining = 0 }, .unlimited)
    }

    func testTheTrialShowsWhatIsLeft() {
        XCTAssertEqual(offer(), .trial(remaining: 2))
        XCTAssertEqual(offer { $0.trialRemaining = 1 }, .trial(remaining: 1))
        XCTAssertEqual(offer { $0.trialRemaining = 5 }, .trial(remaining: 2))
    }

    func testAnUnknownCountIsNotShown() {
        XCTAssertEqual(offer { $0.trialRemaining = 1; $0.trialRemainingIsKnown = false }, .trial(remaining: nil))
        XCTAssertEqual(offer { $0.trialRemaining = 0; $0.trialRemainingIsKnown = false }, .hidden)
    }

    func testACooldownThatHasPassedBringsTheTrialBack() {
        XCTAssertEqual(offer { $0.trialRemaining = 0; $0.trialCooldownUntil = 999_000 }, .trial(remaining: nil))
        XCTAssertEqual(offer { $0.trialRemaining = 0; $0.trialCooldownUntil = 1_000_100 }, .hidden)
    }

    func testTheTrialIsOfferedOnlyUnderIncomingMessages() {
        XCTAssertEqual(offer { $0.isIncoming = false }, .hidden)
        XCTAssertEqual(offer { $0.isIncoming = false; $0.isPremium = true }, .unlimited)
        XCTAssertEqual(offer { $0.isIncoming = false; $0.isBoosted = true }, .unlimited)
    }

    func testNoTrialLeftNoButton() {
        XCTAssertEqual(offer { $0.trialRemaining = 0 }, .hidden)
        XCTAssertEqual(offer { $0.trialWeeklyCount = 0 }, .hidden)
        XCTAssertEqual(offer { $0.trialCooldownUntil = 1_000_100 }, .hidden)
        XCTAssertEqual(offer { $0.trialCooldownUntil = 999_000 }, .trial(remaining: nil))
        XCTAssertEqual(offer { $0.durationSeconds = 300.0 }, .hidden)
    }

    func testNeverInASecretChatNorWithoutAnOnDeviceResultNorWhenTurnedOff() {
        XCTAssertEqual(offer { $0.isSecretChat = true; $0.isPremium = true }, .hidden)
        XCTAssertEqual(offer { $0.isCloudMessage = false; $0.isPremium = true }, .hidden)
        XCTAssertEqual(offer { $0.hasOnDeviceResult = false; $0.isPremium = true }, .hidden)
        XCTAssertEqual(offer { $0.showsButton = false; $0.isPremium = true }, .hidden)
    }

    func testTextSwitchOffers() {
        XCTAssertTrue(TranscribeOnServerRule.offersDeviceText(deviceTextIsStored: true, serverChosen: true))
        XCTAssertFalse(TranscribeOnServerRule.offersDeviceText(deviceTextIsStored: true, serverChosen: false))
        XCTAssertFalse(TranscribeOnServerRule.offersDeviceText(deviceTextIsStored: false, serverChosen: true))
        XCTAssertTrue(TranscribeOnServerRule.offersServerText(serverTextIsKept: true, serverChosen: false))
        XCTAssertFalse(TranscribeOnServerRule.offersServerText(serverTextIsKept: true, serverChosen: true))
        XCTAssertFalse(TranscribeOnServerRule.offersServerText(serverTextIsKept: false, serverChosen: false))
    }

    func testTranscribeRoute() {
        func route(_ switchOn: Bool, _ deviceRuns: Bool, _ serverChosen: Bool, _ secret: Bool) -> TranscribeButtonRoute {
            return TranscribeOnServerRule.route(switchOn: switchOn, deviceRuns: deviceRuns, serverChosen: serverChosen, isSecretChat: secret)
        }
        XCTAssertEqual(route(true, true, false, false), .device)
        XCTAssertEqual(route(true, false, false, false), .deviceUnavailable)
        XCTAssertEqual(route(false, false, false, false), .server)
        XCTAssertEqual(route(true, true, true, false), .server)
        XCTAssertEqual(route(true, true, true, true), .device)
        XCTAssertEqual(route(true, false, true, true), .deviceUnavailable)
        XCTAssertEqual(route(false, false, false, true), .deviceUnavailable)
    }

    func testLinesUnderTheText() {
        let offer = TranscribeOnServerOffer.unlimited
        XCTAssertEqual(TranscribeServerLine.lines(offer: offer, deviceFailed: false, deviceTextIsStored: true, serverTextIsKept: false, serverChosen: false).map { $0.action }, [.askServer])
        XCTAssertEqual(TranscribeServerLine.lines(offer: offer, deviceFailed: true, deviceTextIsStored: false, serverTextIsKept: false, serverChosen: false).map { $0.highlighted }, [true])
        XCTAssertEqual(TranscribeServerLine.lines(offer: offer, deviceFailed: false, deviceTextIsStored: true, serverTextIsKept: true, serverChosen: false).map { $0.action }, [.showServerText])
        XCTAssertEqual(TranscribeServerLine.lines(offer: .hidden, deviceFailed: false, deviceTextIsStored: true, serverTextIsKept: false, serverChosen: true).map { $0.action }, [.showDeviceText])
        XCTAssertEqual(TranscribeServerLine.lines(offer: .hidden, deviceFailed: false, deviceTextIsStored: true, serverTextIsKept: false, serverChosen: false), [])
    }

    func testTrialMemo() {
        let suite = "TranscribeOnServerRuleTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail() }
        defaults.removePersistentDomain(forName: suite)
        let memo = TranscribeTrialMemo(defaults: defaults)
        XCTAssertFalse(memo.isKnown(accountId: "1", remaining: 2, cooldownUntil: nil, now: 100))
        memo.noteServerAnswer(accountId: "1", remaining: 2, cooldownUntil: nil, now: 100)
        XCTAssertTrue(memo.isKnown(accountId: "1", remaining: 2, cooldownUntil: nil, now: 200))
        XCTAssertFalse(memo.isKnown(accountId: "1", remaining: 1, cooldownUntil: nil, now: 200))
        XCTAssertFalse(memo.isKnown(accountId: "1", remaining: 2, cooldownUntil: 5, now: 200))
        XCTAssertTrue(memo.isKnown(accountId: "1", remaining: 2, cooldownUntil: nil, now: 100 + TranscribeTrialMemo.validSeconds - 1))
        XCTAssertFalse(memo.isKnown(accountId: "1", remaining: 2, cooldownUntil: nil, now: 100 + TranscribeTrialMemo.validSeconds))
        memo.noteServerAnswer(accountId: "1", remaining: 0, cooldownUntil: nil, now: 300)
        XCTAssertFalse(memo.isKnown(accountId: "1", remaining: 2, cooldownUntil: nil, now: 300))
    }
}
