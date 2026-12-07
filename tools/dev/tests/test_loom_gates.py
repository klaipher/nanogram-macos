"""Nanogram never fetches Loom screens, demos or plugins at run time, and the store edition leaves out Loom Developer."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


class LoomRuntimeDownloadGateTests(unittest.TestCase):
    def test_the_screen_updater_is_gated_off_under_nanogram(self):
        source = text("Telegram-Mac/packages-integration/hooks/LoomUpdatesInstall.swift")
        body = source[source.index("func loomUpdatesConfiguration"):]
        self.assertRegex(body[:200], r"#if NANOGRAM\s+return nil\s+#else")
        self.assertRegex(source, r"#elseif NANOGRAM\s+return false")

    def test_the_demo_download_is_gated_off_under_nanogram(self):
        runner = text("packages/AssistantStudio/Sources/AssistantStudio/LoomDeveloperDemos.swift")
        self.assertRegex(runner, r"func refresh\(\) \{\s+#if NANOGRAM\s+return\s+#else")
        library = text("packages/SettingsUI/Sources/SettingsUI/LoomDeveloperLoomLibrary.swift")
        self.assertRegex(library, r"loomdev\.downloadDemos\"\) \{ _, _ in\s+#if !NANOGRAM")

    def test_no_stamp_or_repository_is_configured(self):
        plist = text("Telegram-Mac/Info.plist")
        self.assertNotIn("TGLoomABI", plist)
        self.assertNotIn("TGLoomFlavour", plist)
        for path in list((ROOT / "nanogram").rglob("*.xcconfig")):
            content = path.read_text(encoding="utf-8")
            self.assertNotRegex(content, r"LOOM_PLUGIN_(REPOSITORY_URL|PUBLISHER_KEY)\s*=\s*\S", str(path))


class LoomStoreEditionTests(unittest.TestCase):
    def test_app_target_loom_developer_gates_pair_with_the_store_flag(self):
        for path in ["Telegram-Mac/app/main.swift", "Telegram-Mac/packages-integration/hooks/LoomEditorInstall.swift",
                     "Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift"]:
            for line in text(path).splitlines():
                if re.match(r"\s*#if .*!APP_STORE", line) and not re.search(r"!NANOGRAM(?![_A-Z])", line):
                    self.assertIn("!NANOGRAM_MAS", line, path)

    def test_the_auth_update_hook_has_no_sparkle_in_the_store_edition(self):
        source = text("Telegram-Mac/packages-integration/hooks/AuthUIHooksInstall.swift")
        self.assertIn("#elseif !NANOGRAM_MAS\nimport Sparkle", source)
        self.assertIn("#elseif NANOGRAM_MAS\n        return nil", source)


class NanogramOptionsAreSensitiveTests(unittest.TestCase):
    def test_library_is_sensitive(self):
        source = text("packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift")
        line = next(l for l in source.splitlines() if 'LoomLibrary(name: "nanogramOptions"' in l)
        self.assertIn("sensitive: .security", line)


if __name__ == "__main__":
    unittest.main()
