import json
import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]
SETTINGS = ROOT / "packages/SettingsUI/Sources/SettingsUI"
LOOM = SETTINGS / "Loom/settings.developer.loom"
FIXTURE = SETTINGS / "Loom/settings.developer.mock.json"
LIBRARY = SETTINGS / "DeveloperLoomLibrary.swift"


class DeveloperSwitchTests(unittest.TestCase):
    def test_retired_controls_are_not_exposed_or_written(self):
        for path in (LOOM, FIXTURE, LIBRARY):
            with self.subTest(path=path):
                self.assertNotRegex(path.read_text(), r"(?i)animateInputEmoji|nativeGraphicContext")

    def test_static_switches_have_data_and_actions(self):
        screen = LOOM.read_text()
        library = LIBRARY.read_text()
        fixture = json.loads(FIXTURE.read_text())
        initial = fixture["libraries"]["developer.settings"]["value"]
        updates = fixture["update"]["settings"]
        switches = set(re.findall(r'developer\.set\("(\w+)"', screen))
        self.assertTrue({"logs", "compactMemory", "network", "downloads", "debugWebApp"} <= switches)
        for key in switches - {"inspector", "inspectorInput"}:
            with self.subTest(key=key):
                self.assertIn(key, initial)
                self.assertIn(key, updates)
                self.assertIn(f'"{key}":', library)
                self.assertIn(f'case "{key}":', library)
