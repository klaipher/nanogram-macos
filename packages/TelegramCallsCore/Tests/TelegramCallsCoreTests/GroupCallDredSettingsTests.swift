import XCTest
import TelegramVoip
@testable import TelegramCallsCore

final class GroupCallDredSettingsTests: XCTestCase {
    private func resolve(_ data: [String: Any]?) -> GroupCallDredSettings {
        return GroupCallDredSettings.resolve(
            lossValue: data?[GroupCallDredSettings.lossAppConfigurationKey],
            receiveKillswitchValue: data?[GroupCallDredSettings.receiveKillswitchAppConfigurationKey]
        )
    }

    func testKeysAreUpstreams() {
        XCTAssertEqual(GroupCallDredSettings.lossAppConfigurationKey, "group_call_dred_loss")
        XCTAssertEqual(GroupCallDredSettings.receiveKillswitchAppConfigurationKey, "ios_killswitch_disable_group_call_dred_receive")
        XCTAssertEqual(GroupCallDredSettings.defaultFixedPacketLossPercent, 25)
    }

    func testNoConfigurationSendsTheDefaultAndReceives() {
        XCTAssertEqual(resolve(nil), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
        XCTAssertEqual(resolve([:]), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
    }

    func testTrueSendsTheDefault() {
        XCTAssertEqual(resolve(["group_call_dred_loss": true]).fixedPacketLossPercent, 25)
    }

    func testFalseOrZeroSendsNothingAndStillReceives() {
        XCTAssertEqual(resolve(["group_call_dred_loss": false]).fixedPacketLossPercent, 0)
        XCTAssertEqual(resolve(["group_call_dred_loss": 0.0]).fixedPacketLossPercent, 0)
        XCTAssertTrue(resolve(["group_call_dred_loss": false]).receiveEnabled)
    }

    func testALossFigureIsClampedToAPercentage() {
        XCTAssertEqual(resolve(["group_call_dred_loss": 40.0]).fixedPacketLossPercent, 40)
        XCTAssertEqual(resolve(["group_call_dred_loss": 150.0]).fixedPacketLossPercent, 100)
        XCTAssertEqual(resolve(["group_call_dred_loss": -3.0]).fixedPacketLossPercent, 0)
        XCTAssertEqual(resolve(["group_call_dred_loss": Double.nan]).fixedPacketLossPercent, 25)
    }

    func testAValueOfAnotherTypeIsTheDefault() {
        XCTAssertEqual(resolve(["group_call_dred_loss": "0"]).fixedPacketLossPercent, 25)
        XCTAssertEqual(resolve(["group_call_dred_loss": [25.0]]).fixedPacketLossPercent, 25)
    }

    func testTheKillswitchTurnsReceivingOff() {
        XCTAssertFalse(resolve(["ios_killswitch_disable_group_call_dred_receive": true]).receiveEnabled)
        XCTAssertFalse(resolve(["ios_killswitch_disable_group_call_dred_receive": 1.0]).receiveEnabled)
        XCTAssertTrue(resolve(["ios_killswitch_disable_group_call_dred_receive": 0.0]).receiveEnabled)
        XCTAssertTrue(resolve(["ios_killswitch_disable_group_call_dred_receive": false]).receiveEnabled)
        XCTAssertTrue(resolve(["ios_killswitch_disable_group_call_dred_receive": "1"]).receiveEnabled)
        XCTAssertEqual(resolve(["ios_killswitch_disable_group_call_dred_receive": true]).fixedPacketLossPercent, 25)
    }

    func testABridgeWithoutDredGetsNothing() {
        let settings = resolve(["group_call_dred_loss": 40.0])
        XCTAssertEqual(settings.available(bridgeSupportsDred: true), settings)
        XCTAssertEqual(settings.available(bridgeSupportsDred: false), .off)
        XCTAssertEqual(GroupCallDredSettings.off, GroupCallDredSettings(fixedPacketLossPercent: 0, receiveEnabled: false))
    }

    func testTheMacBridgeSupportsDred() {
        XCTAssertTrue(OngoingGroupCallContext.supportsOpusDred)
        XCTAssertEqual(resolve(nil).available(bridgeSupportsDred: OngoingGroupCallContext.supportsOpusDred), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
    }

    func testLogLine() {
        XCTAssertEqual(
            resolve(nil).logLine(serverLoss: nil, bridgeSupportsDred: true),
            "Opus DRED: send 25%, receive on (server group_call_dred_loss: absent, weights: built in)"
        )
        XCTAssertEqual(
            resolve(["group_call_dred_loss": false, "ios_killswitch_disable_group_call_dred_receive": true]).logLine(serverLoss: false, bridgeSupportsDred: true),
            "Opus DRED: send off, receive off (server group_call_dred_loss: false, weights: built in)"
        )
        XCTAssertEqual(
            GroupCallDredSettings.off.logLine(serverLoss: 40.0, bridgeSupportsDred: false),
            "Opus DRED: send off, receive off (server group_call_dred_loss: 40.0, weights: built in, not in this build)"
        )
    }
}
