import Foundation

struct GroupCallDredSettings: Equatable {
    static let lossAppConfigurationKey = "group_call_dred_loss"
    static let receiveKillswitchAppConfigurationKey = "ios_killswitch_disable_group_call_dred_receive"

    static let defaultFixedPacketLossPercent: Int32 = 25

    var fixedPacketLossPercent: Int32
    var receiveEnabled: Bool

    static func resolve(lossValue: Any?, receiveKillswitchValue: Any?) -> GroupCallDredSettings {
        var loss = GroupCallDredSettings.defaultFixedPacketLossPercent
        if let enabled = lossValue as? Bool {
            loss = enabled ? GroupCallDredSettings.defaultFixedPacketLossPercent : 0
        } else if let value = lossValue as? Double, value.isFinite {
            loss = Int32(exactly: max(0.0, min(100.0, value)).rounded(.towardZero)) ?? GroupCallDredSettings.defaultFixedPacketLossPercent
        }
        let receiveEnabled = !GroupCallDredSettings.switchIsOn(receiveKillswitchValue)
        return GroupCallDredSettings(fixedPacketLossPercent: loss, receiveEnabled: receiveEnabled)
    }

    static func switchIsOn(_ value: Any?) -> Bool {
        if let value = value as? Double {
            return value != 0.0
        }
        if let value = value as? Bool {
            return value
        }
        return false
    }

    static let off = GroupCallDredSettings(fixedPacketLossPercent: 0, receiveEnabled: false)

    func available(bridgeSupportsDred: Bool) -> GroupCallDredSettings {
        return bridgeSupportsDred ? self : .off
    }

    var needsWeights: Bool {
        return self.fixedPacketLossPercent > 0 || self.receiveEnabled
    }

    func logLine(serverLoss: Any?, bridgeSupportsDred: Bool) -> String {
        let send = self.fixedPacketLossPercent > 0 ? "\(self.fixedPacketLossPercent)%" : "off"
        let receive = self.receiveEnabled ? "on" : "off"
        let server = serverLoss.flatMap { "\($0)" } ?? "absent"
        return "Opus DRED: send \(send), receive \(receive) (server group_call_dred_loss: \(server), weights: built in\(bridgeSupportsDred ? "" : ", not in this build"))"
    }
}
