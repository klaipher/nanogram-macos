import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]


class PlatformAdapterTests(unittest.TestCase):
    def test_call_transitions_and_synthetic_keys_avoid_obsolete_window_api(self):
        transition = (ROOT / "packages/CallVideoLayer/Sources/CallWindowTransition.swift").read_text()
        self.assertNotIn("disableScreenUpdatesUntilFlush()", transition)
        window = (ROOT / "packages/LoomAppKit/Sources/LoomAppKit/Window.swift").read_text()
        event = window.split("func sendKeyEvent(", 1)[1].split("\n    }", 1)[0]
        self.assertIn("NSEvent.keyEvent(with: .keyDown", event)
        self.assertIn("context: nil", event)
        self.assertIn("sendEvent(event)", event)

    def test_shortcuts_keep_their_actions_and_include_metadata(self):
        source = (ROOT / "Telegram-Mac/app/AgentScripting.swift").read_text()
        actions = re.findall(r"AppShortcut\(intent: (\w+)\(\), (.*)\)", source)
        self.assertTrue({"AskTelegramAgentIntent", "TelegramUnreadCountIntent", "OpenChatIntent", "SendMessageIntent"} <=
                        {name for name, _ in actions})
        for name, arguments in actions:
            with self.subTest(name=name):
                self.assertIn(r"\(.applicationName)", arguments)
                self.assertRegex(arguments, r'shortTitle: "[^"]+"')
                self.assertRegex(arguments, r'systemImageName: "[^"]+"')

    def test_separator_policy_follows_window_mode(self):
        source = (ROOT / "packages/LoomAppKit/Sources/LoomAppKit/Window.swift").read_text()
        chrome = source.split("func applyChrome(", 1)[1].split("\n    }", 1)[0]
        compact, standard = chrome.split("case .standard:", 1)
        self.assertIn("titlebarSeparatorStyle = .automatic", compact)
        self.assertIn("titlebarSeparatorStyle = .none", standard)
        self.assertNotIn("showsBaselineSeparator", chrome)
        for path in ("Telegram-Mac/account/SupportAccountContext.swift",
                     "packages/CallsUI/Sources/CallsUI/DesktopCapturerWindow.swift",
                     "packages/TelegramComponents/Sources/TelegramComponents/DetachedWindowControls.swift"):
            with self.subTest(path=path):
                self.assertIn("titlebarSeparatorStyle = .none", (ROOT / path).read_text())
