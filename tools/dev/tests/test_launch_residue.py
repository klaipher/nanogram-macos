"""Launch and hidden-app residue (r1215 L-01): the wallpaper SVG is rendered off the main thread, and a hidden app gives its caches back after 15 s."""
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
    def test_the_builtin_wallpaper_is_prewarmed_on_a_utility_queue_at_launch(self):
        theme = text("packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift")
        body = theme[theme.index("public func prewarmBuiltinBackground()"):][:400]
        self.assertIn("DispatchQueue.global(qos: .utility).async", body)
        app = text("Telegram-Mac/app/AppDelegate.swift")
        self.assertRegex(app, r"memoryPressureMonitor = MemoryPressureMonitor\(\)\s+prewarmBuiltinBackground\(\)")
        self.assertNotIn("Bundle.main.url(forResource: \"builtin-wallpaper-svg\", withExtension: nil)!", theme)

    def test_a_hidden_app_releases_after_seconds_not_minutes(self):
        monitor = text("Telegram-Mac/utils/MemoryPressureMonitor.swift")
        match = re.search(r"unusedReleaseDelay: Double = (\d+)(?: \* (\d+))?,", monitor)
        self.assertIsNotNone(match)
        seconds = int(match.group(1)) * (int(match.group(2)) if match.group(2) else 1)
        self.assertLessEqual(seconds, 30)


if __name__ == "__main__":
    unittest.main()
