import Foundation
import NanogramDebug
import SwiftSignalKit
import TelegramContext
import TelegramCore

/// Owner decision 2026-12-15: News is shown to every account whatever the server's `news_feed` says, behind the
/// Nanogram Features switch "News" (default on). Off hides the tab and Add to News and stops every feed request
/// (the core's `newsFeedSwitchIsOn`). The server's own refusals (PREMIUM_ACCOUNT_REQUIRED, ACCESS_DENIED) are shown
/// by News's own error states.
public let newsFeedSwitchOptionId = "news.enabled"

public let newsFeedSwitchOption = NanogramDebugOption.toggle(id: newsFeedSwitchOptionId, section: "News", title: "News", detail: "Shows the News tab. Off hides it and Telegram receives no News requests.", defaultValue: true).userFacing("Shows the News tab. Off hides it and Telegram receives no News requests.")

/// The switch's value. A settings object that has not registered the option yet counts as on (the default), so a
/// read before the app registers its options never hides News.
public func isNewsFeedSwitchOn(settings: NanogramDebugSettings = NanogramDebugSettings.shared) -> Bool {
    guard settings.option(newsFeedSwitchOptionId) != nil else {
        return true
    }
    return settings.bool(newsFeedSwitchOptionId)
}

public enum NewsFeedAvailability: Equatable {
    case available
    case unavailable
}

public func newsFeedAvailability(isSwitchedOn: Bool = isNewsFeedSwitchOn(), apiIsAvailable: Bool = newsFeedApiIsAvailable) -> NewsFeedAvailability {
    return apiIsAvailable && isSwitchedOn ? .available : .unavailable
}

public func isNewsFeedEnabled(isSwitchedOn: Bool = isNewsFeedSwitchOn(), apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    return newsFeedAvailability(isSwitchedOn: isSwitchedOn, apiIsAvailable: apiIsAvailable) == .available
}

public func isNewsFeedEnabled(context: any AccountContextProtocol) -> Bool {
    return isNewsFeedEnabled()
}

public func newsFeedEnabled(context: any AccountContextProtocol, settings: NanogramDebugSettings = NanogramDebugSettings.shared) -> Signal<Bool, NoError> {
    return Signal { subscriber in
        subscriber.putNext(isNewsFeedEnabled(isSwitchedOn: isNewsFeedSwitchOn(settings: settings)))
        let observation = settings.observe(newsFeedSwitchOptionId) { settings in
            subscriber.putNext(isNewsFeedEnabled(isSwitchedOn: isNewsFeedSwitchOn(settings: settings)))
        }
        return ActionDisposable {
            observation.cancel()
        }
    }
    |> distinctUntilChanged
}

struct NewsFeedAccessGate {
    enum Action: Equatable {
        case preload
        case retryForYou
        case retryAdded
    }

    private(set) var isEnabled: Bool?
    private(set) var isPreloadRequested = false
    private(set) var didPreload = false

    mutating func beginPreload(fallback: () -> Bool) -> Bool {
        isPreloadRequested = true
        guard !didPreload, isEnabled ?? fallback() else {
            return false
        }
        didPreload = true
        return true
    }

    mutating func update(_ isEnabled: Bool, forYouFailed: Bool, addedFailed: Bool) -> [Action] {
        let regained = self.isEnabled == false && isEnabled
        self.isEnabled = isEnabled
        guard isEnabled else {
            return []
        }
        if !didPreload {
            guard isPreloadRequested else {
                return []
            }
            didPreload = true
            return [.preload]
        }
        guard regained else {
            return []
        }
        var actions: [Action] = []
        if forYouFailed {
            actions.append(.retryForYou)
        }
        if addedFailed {
            actions.append(.retryAdded)
        }
        return actions
    }
}

struct NewsFeedAccessEffects {
    let startFeeds: () -> Void
    let retryForYou: () -> Void
    let retryAdded: () -> Void
}

final class NewsFeedAccessCoordinator {
    private var gate = NewsFeedAccessGate()
    private let effects: NewsFeedAccessEffects

    init(effects: NewsFeedAccessEffects) {
        self.effects = effects
    }

    func update(_ isEnabled: Bool, forYouFailed: Bool, addedFailed: Bool) {
        for action in gate.update(isEnabled, forYouFailed: forYouFailed, addedFailed: addedFailed) {
            switch action {
            case .preload:
                effects.startFeeds()
            case .retryForYou:
                effects.retryForYou()
            case .retryAdded:
                effects.retryAdded()
            }
        }
    }

    func preload(fallback: () -> Bool) {
        if gate.beginPreload(fallback: fallback) {
            effects.startFeeds()
        }
    }
}
