"""Nanogram behaviour the 13.5.0 merge had to put back on top of upstream's moved code (2026-12-15).

Each test pins one place where upstream moved or rewrote a file and our change has to live in the new home.
"""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def read(relative):
    return (ROOT / relative).read_text()


class CodeHighlightingLockdownTests(unittest.TestCase):
    SOURCE = "packages/InstantPageRendering/Sources/InstantPageRendering/CodeSyntax.swift"

    def test_lockdown_never_sends_code_to_the_highlighter(self):
        text = read(self.SOURCE)
        self.assertEqual(text.count("HardenedMediaPolicy.current.allowsCodeHighlighting"), 2)
        syntax = text[text.index("public static func syntax("):text.index("public static func cachedSyntax(")]
        self.assertLess(syntax.index("allowsCodeHighlighting"), syntax.index("CodeHighlightClient.shared.highlight"))
        cached = text[text.index("public static func cachedSyntax("):]
        self.assertLess(cached.index("allowsCodeHighlighting"), cached.index("CodeHighlightClient.shared.cachedSpans"))

    def test_the_package_reaches_the_policy(self):
        self.assertIn('.product(name: "HardenedMedia", package: "HardenedMedia")', read("packages/InstantPageRendering/Package.swift"))


class PreviewSenderPlaintextTests(unittest.TestCase):
    def test_a_promoted_app_file_is_exported_not_copied(self):
        text = read("packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift")
        start = text.index("private func promoteAppFileAndInsert")
        body = text[start:text.index("func insertAdditionUrls", start)]
        self.assertIn("PreparedAppAttachment", body)
        self.assertLess(body.index("deliverOn(resourcesQueue)"), body.index("PreparedAppAttachment"))
        self.assertLess(body.index("PreparedAppAttachment"), body.index("deliverOnMainQueue"))
        helper = text[text.index("final class PreparedAppAttachment"):text.index("func prepareLatestPreview")]
        self.assertIn("data.export(to: url.path)", helper)
        self.assertNotIn("copyItem(", helper + body)
        self.assertNotIn("data.path", helper + body)


class WalletEditionGateTests(unittest.TestCase):
    WALLET_UI = "packages/WalletUI/Sources/WalletUI/"

    def test_wallet_ui_asks_the_edition_aware_hook(self):
        offenders = []
        for path in (ROOT / self.WALLET_UI).glob("*.swift"):
            text = path.read_text(errors="replace")
            if re.search(r"WalletConfiguration\.with\(appConfiguration: [^)]*\)\.isAvailable", text):
                offenders.append(path.name)
        self.assertEqual(offenders, [])

    def test_the_environment_and_hooks_carry_the_gate(self):
        self.assertIn("hooks.walletIsAvailable(appConfiguration)", read(self.WALLET_UI + "WalletAccountEnvironment.swift"))
        installer = read("Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift")
        self.assertGreaterEqual(installer.count("walletIsAvailable: { walletIsAvailable(appConfiguration: $0) }"), 2)


class NewsSwitchTests(unittest.TestCase):
    CONFIG = "packages/NewsUI/Sources/NewsUI/NewsFeedConfiguration.swift"

    def test_news_does_not_read_the_server_or_premium(self):
        text = read(self.CONFIG)
        self.assertNotIn("appConfiguration", text)
        self.assertNotIn("isPremium", text)
        self.assertIn('"news.enabled"', text)
        self.assertIn("defaultValue: true", text)

    def test_the_app_registers_the_switch_and_sets_the_core(self):
        text = read("Telegram-Mac/app/AppDelegate.swift")
        self.assertIn("settings.register(newsFeedSwitchOption)", text)
        self.assertIn("newsFeedSwitchIsOn.swap(", text)
        self.assertIn("isNewsFeedSwitchOn()", read("Telegram-Mac/account/AccountContext.swift"))

    def test_the_agent_follows_the_switch_only(self):
        text = read("Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift")
        block = text[text.index("hooks.newsAccess"):][:600]
        self.assertNotIn("isPremium", block)
        self.assertNotIn("appConfiguration", block)


class NotificationHooksTests(unittest.TestCase):
    def test_focus_filter_and_communication_keys_are_installed(self):
        text = read("Telegram-Mac/packages-integration/hooks/NotificationListenerHooksInstall.swift")
        for needle in ("AppChatFocusFolders.shared.needsChatDetails", "AppChatFocusFolders.shared.allows", "CommunicationNotificationInfo.conversationKey", "CommunicationNotificationInfo.accountKey"):
            self.assertIn(needle, text)

    def test_the_listener_consults_them(self):
        text = read("packages/NotificationsCore/Sources/NotificationsCore/NotificationListener.swift")
        self.assertIn("hooks.focusChat(", text)
        self.assertIn("self.hooks.allowsDelivery(", text)
        self.assertIn("self.hooks.communicationInfo(", text)


class LockedAssistantScreensTests(unittest.TestCase):
    def test_nanogram_screens_stay_locked_for_the_assistant(self):
        text = read("Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift")
        self.assertEqual(text.count("LocalAgentActionDispatcher.isLockedScreen("), 1, "only nanogramIsLockedScreen asks the package; callers use nanogramIsLockedScreen")
        for prefix in ("settings.developer", "settings.nanogramfeatures", "settings.lockdown", "alerts.lockdown", "sessions.", "passport.", "input.password"):
            self.assertIn(f'"{prefix}"', text)


if __name__ == "__main__":
    unittest.main()
