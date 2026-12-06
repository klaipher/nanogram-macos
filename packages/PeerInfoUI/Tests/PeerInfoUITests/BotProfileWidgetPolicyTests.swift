import XCTest
import Postbox
import TelegramCore
import WidgetSandbox
import HTMLBubbles
@testable import PeerInfoUI
@testable import LockdownMode

final class BotProfileWidgetPolicyTests: XCTestCase {
    func testRestrictedMiniAppsStartOnNativeInfoBeforeCreatingAProfileWidget() {
        let suite = "BotProfileWidgetPolicyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        XCTAssertFalse(UserInfoState().showsBotInfo)
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.ask, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
        for rule in [LockdownMode.Rule.never] {
            LockdownMode.setRule(rule, for: .miniApps)
            XCTAssertTrue(UserInfoState().showsBotInfo)
            XCTAssertTrue(UserInfoState(editingState: nil, savingData: false, updatingPhotoState: nil, suggestingPhotoState: nil, businessHoursRevealed: false, businessHoursDisplayMyTimezone: true).showsBotInfo)
        }
        LockdownMode.setRule(.allow, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
        LockdownMode.isEnabled = false
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
    }

    private func widget(payload: Data = Data([1]), canQuery: Bool = false, backgroundQuery: Bool = false, chatData: Data? = nil, publicData: Data? = nil) -> BotProfileWidget {
        return BotProfileWidget(canQuery: canQuery, backgroundQuery: backgroundQuery, payload: payload, publicData: publicData, publicDataHash: nil, chatData: chatData)
    }

    private func user(isBot: Bool) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), accessHash: nil, firstName: "Bot", lastName: nil, username: "widget_bot", phone: nil, photo: [], botInfo: isBot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func cachedData(widget: BotProfileWidget?) -> CachedUserData {
        return CachedUserData().withUpdatedBotProfileWidget(widget)
    }

    func testWidgetSwitchOffKeepsTheNormalBotProfile() {
        let cached = cachedData(widget: widget())
        let found = BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cached, isEditing: false, apiAvailable: true, widgetsEnabled: false)
        XCTAssertNil(found)
        XCTAssertFalse(BotProfileWidgetPolicy.showsPage(widget: found, showsInfo: false, miniAppsRule: .allow))
    }

    func testWidgetSwitchOnOpensTheWidgetPage() {
        let payload = widget(payload: Data([3]), canQuery: true)
        let found = BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cachedData(widget: payload), isEditing: false, apiAvailable: true, widgetsEnabled: true)
        XCTAssertEqual(found, payload)
        XCTAssertTrue(BotProfileWidgetPolicy.showsPage(widget: found, showsInfo: false, miniAppsRule: .allow))
        XCTAssertTrue(BotProfileWidgetPolicy.showsPage(widget: found, showsInfo: false, miniAppsRule: .ask))
        XCTAssertFalse(BotProfileWidgetPolicy.showsPage(widget: found, showsInfo: true, miniAppsRule: .allow))
        XCTAssertFalse(BotProfileWidgetPolicy.showsPage(widget: found, showsInfo: false, miniAppsRule: .never))
    }

    func testWidgetPageNeedsABotWithAWidgetOutsideEditingAndTheApi() {
        let cached = cachedData(widget: widget())
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cached, isEditing: true, apiAvailable: true, widgetsEnabled: true))
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cached, isEditing: false, apiAvailable: false, widgetsEnabled: true))
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: false), cachedData: cached, isEditing: false, apiAvailable: true, widgetsEnabled: true))
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cachedData(widget: nil), isEditing: false, apiAvailable: true, widgetsEnabled: true))
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: nil, isEditing: false, apiAvailable: true, widgetsEnabled: true))
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: nil, cachedData: cached, isEditing: false, apiAvailable: true, widgetsEnabled: true))
        XCTAssertFalse(BotProfileWidgetPolicy.showsPage(widget: nil, showsInfo: false, miniAppsRule: .allow))
    }

    func testWidgetPageFollowsNanogramsMessageWidgetSwitchByDefault() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: MessageWidgetsSwitch.defaultsKey)
        defer {
            if let previous {
                defaults.set(previous, forKey: MessageWidgetsSwitch.defaultsKey)
            } else {
                defaults.removeObject(forKey: MessageWidgetsSwitch.defaultsKey)
            }
        }
        let payload = widget()
        let cached = cachedData(widget: payload)
        defaults.removeObject(forKey: MessageWidgetsSwitch.defaultsKey)
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cached, isEditing: false, apiAvailable: true))
        MessageWidgetsSwitch.setEnabled(true, in: defaults)
        XCTAssertEqual(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cached, isEditing: false, apiAvailable: true), payload)
        MessageWidgetsSwitch.setEnabled(false, in: defaults)
        XCTAssertNil(BotProfileWidgetPolicy.widget(peer: user(isBot: true), cachedData: cached, isEditing: false, apiAvailable: true))
    }

    func testMenuKeepsTheDestructiveItemLast() {
        let items = BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: false, isBlocked: false, hasUsername: true)
        XCTAssertEqual(items, [.viewInfo, .openChat, .search, .mute(isMuted: false), .invite, .share, .privacyPolicy, .report, .stopBot(isBlocked: false)])
    }

    func testMenuReflectsMuteAndBlockState() {
        let items = BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: true, isBlocked: true, hasUsername: true)
        XCTAssertTrue(items.contains(.mute(isMuted: true)))
        XCTAssertTrue(items.contains(.stopBot(isBlocked: true)))
    }

    func testShareNeedsAUsername() {
        XCTAssertFalse(BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: false, isBlocked: false, hasUsername: false).contains(.share))
    }

    func testOwnBotKeepsOnlyNavigationItems() {
        XCTAssertEqual(BotProfileWidgetPolicy.menuItems(isSelf: true, isMuted: false, isBlocked: false, hasUsername: true), [.viewInfo, .openChat, .search])
    }

    func testInfoScreenMenuOffersTheWayBackToTheWidget() {
        let items = BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: false, isBlocked: false, hasUsername: true, showsInfo: true)
        XCTAssertEqual(items, [.viewWidget, .openChat, .search, .mute(isMuted: false), .invite, .share, .privacyPolicy, .report, .stopBot(isBlocked: false)])
    }

    func testHostIsRecreatedOnlyWhenPayloadOrFlagsChange() {
        let base = widget(payload: Data([1]), canQuery: false)
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: nil, next: base))
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([2]), canQuery: false)))
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([1]), canQuery: true)))
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([1]), canQuery: false, backgroundQuery: true)))
        XCTAssertFalse(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([1]), canQuery: false, chatData: Data("c".utf8), publicData: Data("p".utf8))))
    }

    func testPrivacyPolicyAcceptsOnlyWebLinks() {
        XCTAssertNotNil(BotProfileWidgetPolicy.privacyPolicyURL("https://example.com/privacy"))
        XCTAssertNotNil(BotProfileWidgetPolicy.privacyPolicyURL("http://example.com/privacy"))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL("javascript:alert(1)"))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL("file:///etc/passwd"))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL(nil))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL(""))
    }

    func testTheWidgetFillsTheProfileUnderTheNavigationBar() {
        let area = BotProfileWidgetPolicy.contentSafeArea()
        XCTAssertEqual(area, WidgetContentSafeArea(top: Double(BotProfileWidgetPolicy.navigationBarHeight)))
        XCTAssertEqual(BotProfileWidgetPolicy.viewportHeight(profileHeight: 800), 800 - BotProfileWidgetPolicy.cardInset * 2)
        XCTAssertEqual(BotProfileWidgetPolicy.viewportHeight(profileHeight: 0), 1)
    }
}
