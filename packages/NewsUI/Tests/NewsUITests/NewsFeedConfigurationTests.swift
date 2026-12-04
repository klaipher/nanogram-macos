import TelegramCore
import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedConfigurationTests: XCTestCase {
    private let devValues: [Double?] = [nil, 0.0, 1.0]

    func testTheKeyIsNewsFeed() {
        XCTAssertEqual(newsFeedAppConfigurationKey, "news_feed")
    }

    func testAccessParsesTheThreeStrings() {
        XCTAssertEqual(newsFeedAccess(appConfiguration: self.configuration(.string("enabled"))), .enabled)
        XCTAssertEqual(newsFeedAccess(appConfiguration: self.configuration(.string("premium"))), .premium)
        XCTAssertEqual(newsFeedAccess(appConfiguration: self.configuration(.string("disabled"))), .disabled)
        XCTAssertNil(newsFeedAccess(appConfiguration: .defaultValue))
        XCTAssertNil(newsFeedAccess(appConfiguration: self.configuration(nil)))
        XCTAssertNil(newsFeedAccess(appConfiguration: self.configuration(.string("Enabled"))))
        XCTAssertNil(newsFeedAccess(appConfiguration: self.configuration(.bool(true))))
        XCTAssertNil(newsFeedAccess(appConfiguration: self.configuration(.number(1))))
    }

    func testEnabledIsForEveryAccount() {
        for dev in self.devValues {
            for isPremium in [false, true] {
                XCTAssertTrue(self.isEnabled(self.configuration(.string("enabled"), dev: dev), isPremium: isPremium))
            }
        }
    }

    func testPremiumIsForPremiumAccounts() {
        for dev in self.devValues {
            let configuration = self.configuration(.string("premium"), dev: dev)
            XCTAssertTrue(self.isEnabled(configuration, isPremium: true))
            XCTAssertFalse(self.isEnabled(configuration, isPremium: false))
        }
    }

    func testDisabledAndUnknownAreOffForEveryAccount() {
        let off: [JSON?] = [nil, .string("disabled"), .string("beta"), .string(""), .bool(true), .number(1)]
        for value in off {
            for dev in self.devValues {
                for isPremium in [false, true] {
                    XCTAssertFalse(self.isEnabled(self.configuration(value, dev: dev), isPremium: isPremium))
                }
            }
        }
        XCTAssertFalse(self.isEnabled(.defaultValue, isPremium: true))
    }

    func testTheOldKeyIsIgnored() {
        for dev in self.devValues {
            var data: [String: JSON] = ["news_feed_enabled": .bool(true)]
            if let dev {
                data["dev"] = .number(dev)
            }
            var configuration = AppConfiguration.defaultValue
            configuration.data = .dictionary(data)
            XCTAssertFalse(self.isEnabled(configuration, isPremium: true))
        }
    }

    func testNewsIsOffWhileTheFeedApiIsParked() {
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: self.configuration(.string("enabled")), isPremium: true, apiIsAvailable: false))
        XCTAssertEqual(isNewsFeedEnabled(appConfiguration: self.configuration(.string("enabled"), dev: nil), isPremium: false), newsFeedApiIsAvailable)
    }

    private func isEnabled(_ configuration: AppConfiguration, isPremium: Bool) -> Bool {
        return isNewsFeedEnabled(appConfiguration: configuration, isPremium: isPremium, apiIsAvailable: true)
    }

    private func configuration(_ value: JSON?, dev: Double? = 1.0) -> AppConfiguration {
        var data: [String: JSON] = [:]
        if let value {
            data[newsFeedAppConfigurationKey] = value
        }
        if let dev {
            data["dev"] = .number(dev)
        }
        var configuration = AppConfiguration.defaultValue
        if !data.isEmpty {
            configuration.data = .dictionary(data)
        }
        return configuration
    }
}
