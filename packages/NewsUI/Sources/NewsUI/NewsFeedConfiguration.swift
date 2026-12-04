import TelegramCore

public let newsFeedAppConfigurationKey = "news_feed"

public enum NewsFeedAccess: Equatable {
    case enabled
    case premium
    case disabled
}

public func newsFeedAccess(appConfiguration: AppConfiguration) -> NewsFeedAccess? {
    guard let data = appConfiguration.data, let value = data[newsFeedAppConfigurationKey] as? String else {
        return nil
    }
    switch value {
    case "enabled":
        return .enabled
    case "premium":
        return .premium
    case "disabled":
        return .disabled
    default:
        return nil
    }
}

public func isNewsFeedEnabled(appConfiguration: AppConfiguration, isPremium: Bool, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    guard apiIsAvailable else {
        return false
    }
    switch newsFeedAccess(appConfiguration: appConfiguration) {
    case .enabled:
        return true
    case .premium:
        return isPremium
    case .disabled, nil:
        return false
    }
}
