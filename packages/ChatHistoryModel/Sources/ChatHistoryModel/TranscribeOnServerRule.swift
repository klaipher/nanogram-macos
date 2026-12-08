import Foundation

public enum TranscribeOnServerOffer: Equatable {
    case hidden
    case unlimited
    case trial(remaining: Int32?)
}

public enum TranscribeOnServerRule {
    public struct Input: Equatable {
        public var showsButton: Bool
        public var isSecretChat: Bool
        public var isCloudMessage: Bool
        public var isIncoming: Bool
        public var hasOnDeviceResult: Bool
        public var isPremium: Bool
        public var isBoosted: Bool
        public var trialWeeklyCount: Int32
        public var trialRemaining: Int32
        public var trialRemainingIsKnown: Bool
        public var trialCooldownUntil: Int32?
        public var now: Int64
        public var durationSeconds: Double
        public var trialMaxDuration: Int32

        public init(showsButton: Bool, isSecretChat: Bool, isCloudMessage: Bool, isIncoming: Bool, hasOnDeviceResult: Bool, isPremium: Bool, isBoosted: Bool, trialWeeklyCount: Int32, trialRemaining: Int32, trialRemainingIsKnown: Bool, trialCooldownUntil: Int32?, now: Int64, durationSeconds: Double, trialMaxDuration: Int32) {
            self.showsButton = showsButton
            self.isSecretChat = isSecretChat
            self.isCloudMessage = isCloudMessage
            self.isIncoming = isIncoming
            self.hasOnDeviceResult = hasOnDeviceResult
            self.isPremium = isPremium
            self.isBoosted = isBoosted
            self.trialWeeklyCount = trialWeeklyCount
            self.trialRemaining = trialRemaining
            self.trialRemainingIsKnown = trialRemainingIsKnown
            self.trialCooldownUntil = trialCooldownUntil
            self.now = now
            self.durationSeconds = durationSeconds
            self.trialMaxDuration = trialMaxDuration
        }
    }

    public static func offer(_ input: Input) -> TranscribeOnServerOffer {
        if !input.showsButton || input.isSecretChat || !input.isCloudMessage || !input.hasOnDeviceResult {
            return .hidden
        }
        if input.isPremium || input.isBoosted {
            return .unlimited
        }
        if input.trialWeeklyCount <= 0 || !input.isIncoming {
            return .hidden
        }
        let remaining: Int32
        let isKnown: Bool
        if let cooldownUntil = input.trialCooldownUntil {
            if Int64(cooldownUntil) > input.now {
                return .hidden
            }
            remaining = max(1, input.trialRemaining)
            isKnown = false
        } else {
            remaining = input.trialRemaining
            isKnown = input.trialRemainingIsKnown
        }
        if remaining <= 0 {
            return .hidden
        }
        if input.durationSeconds >= Double(input.trialMaxDuration) {
            return .hidden
        }
        return .trial(remaining: isKnown ? min(remaining, input.trialWeeklyCount) : nil)
    }

    public static func offersDeviceText(deviceTextIsStored: Bool, serverChosen: Bool) -> Bool {
        return deviceTextIsStored && serverChosen
    }

    public static func offersServerText(serverTextIsKept: Bool, serverChosen: Bool) -> Bool {
        return serverTextIsKept && !serverChosen
    }

    public static func route(switchOn: Bool, deviceRuns: Bool, serverChosen: Bool, isSecretChat: Bool) -> TranscribeButtonRoute {
        if serverChosen && !isSecretChat {
            return .server
        }
        if deviceRuns {
            return .device
        }
        if switchOn || isSecretChat {
            return .deviceUnavailable
        }
        return .server
    }
}

public enum TranscribeButtonRoute: Equatable {
    case server
    case device
    case deviceUnavailable
}

public struct TranscribeServerOfferKey: Equatable {
    public var isPremium: Bool
    public var remainingCount: Int32
    public var cooldownUntilTime: Int32?
    public var buttonEnabled: Bool

    public init(isPremium: Bool = false, remainingCount: Int32 = 0, cooldownUntilTime: Int32? = nil, buttonEnabled: Bool = true) {
        self.isPremium = isPremium
        self.remainingCount = remainingCount
        self.cooldownUntilTime = cooldownUntilTime
        self.buttonEnabled = buttonEnabled
    }
}

public enum TranscribeServerAction: String, Equatable {
    case askServer
    case showDeviceText
    case showServerText
}

public struct TranscribeServerLine: Equatable {
    public enum Kind: Equatable {
        case askServer(TranscribeOnServerOffer)
        case showDeviceText
        case showServerText
    }

    public let kind: Kind
    public let highlighted: Bool

    public init(kind: Kind, highlighted: Bool) {
        self.kind = kind
        self.highlighted = highlighted
    }

    public var action: TranscribeServerAction {
        switch kind {
        case .askServer: return .askServer
        case .showDeviceText: return .showDeviceText
        case .showServerText: return .showServerText
        }
    }

    public static func lines(offer: TranscribeOnServerOffer, deviceFailed: Bool, deviceTextIsStored: Bool, serverTextIsKept: Bool, serverChosen: Bool) -> [TranscribeServerLine] {
        var result: [TranscribeServerLine] = []
        if TranscribeOnServerRule.offersServerText(serverTextIsKept: serverTextIsKept, serverChosen: serverChosen) {
            result.append(TranscribeServerLine(kind: .showServerText, highlighted: false))
        } else if !serverChosen, offer != .hidden {
            result.append(TranscribeServerLine(kind: .askServer(offer), highlighted: deviceFailed))
        }
        if TranscribeOnServerRule.offersDeviceText(deviceTextIsStored: deviceTextIsStored, serverChosen: serverChosen) {
            result.append(TranscribeServerLine(kind: .showDeviceText, highlighted: false))
        }
        return result
    }
}

public struct TranscribeTrialMemo {
    public static let defaultsKey = "nanogram.transcriptionTrialMemo"
    public static let validSeconds: Int64 = 7 * 24 * 3600

    private struct Entry: Codable {
        let remaining: Int32
        let at: Int64
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func load() -> [String: Entry] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let value = try? JSONDecoder().decode([String: Entry].self, from: data) else {
            return [:]
        }
        return value
    }

    private func save(_ value: [String: Entry]) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    public func noteServerAnswer(accountId: String, remaining: Int32, cooldownUntil: Int32?, now: Int64) {
        var value = load()
        if cooldownUntil == nil, remaining > 0 {
            value[accountId] = Entry(remaining: remaining, at: now)
        } else {
            value.removeValue(forKey: accountId)
        }
        save(value)
    }

    public func isKnown(accountId: String, remaining: Int32, cooldownUntil: Int32?, now: Int64) -> Bool {
        if cooldownUntil != nil {
            return false
        }
        guard let entry = load()[accountId] else {
            return false
        }
        return entry.remaining == remaining && now - entry.at < Self.validSeconds
    }
}
