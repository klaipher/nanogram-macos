"""Launch and hidden-app residue (r1215 L-01): the wallpaper SVG is rendered off the main thread, and a hidden app gives its caches back after 60 s."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


class LaunchResidueTests(unittest.TestCase):
    def test_the_builtin_wallpaper_is_prewarmed_where_the_saved_theme_is_applied(self):
        theme = text("packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift")
        body = theme[theme.index("public func prewarmBuiltinBackground(isDark: Bool)"):][:400]
        self.assertIn("DispatchQueue.global(qos: .userInitiated).async", body)
        app = text("Telegram-Mac/app/AppDelegate.swift")
        self.assertNotRegex(app, r"MemoryPressureMonitor\(\)\s+prewarmBuiltinBackground")
        applied = re.findall(r"telegramUpdateTheme\(updateTheme\(with: themeSettings\), window: window, animated: false\)\s+if case \.builtin = themeSettings\.wallpaper\.wallpaper \{\s+prewarmBuiltinBackground\(isDark: themeSettings\.palette\.isDark\)", app)
        self.assertEqual(len(applied), 2)
        self.assertNotIn("Bundle.main.url(forResource: \"builtin-wallpaper-svg\", withExtension: nil)!", theme)

    def test_the_wallpaper_render_does_not_trap_and_each_variant_has_its_own_lock(self):
        theme = text("packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift")
        body = theme[theme.index("private func builtinBackgound(isDark: Bool"):theme.index("#endif", theme.index("private func renderBuiltinBackground"))]
        self.assertNotIn("!._NSImage", body)
        self.assertNotIn("_cgImage!", body)
        store = text("packages/TelegramTheme/Sources/TelegramTheme/BuiltinBackgroundStore.swift")
        self.assertIn("renderLocks[isDark]", store)

    def test_a_hidden_app_releases_after_a_minute_not_after_every_short_switch(self):
        monitor = text("Telegram-Mac/utils/MemoryPressureMonitor.swift")
        match = re.search(r"unusedReleaseDelay: Double = (\d+)(?: \* (\d+))?,", monitor)
        self.assertIsNotNone(match)
        seconds = int(match.group(1)) * (int(match.group(2)) if match.group(2) else 1)
        self.assertGreaterEqual(seconds, 60)
        self.assertLessEqual(seconds, 120)
        self.assertIn("releaseSharedEmoticonPresentation()", monitor)


if __name__ == "__main__":
    unittest.main()
