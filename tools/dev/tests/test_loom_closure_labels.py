import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]


class LoomClosureLabelsTests(unittest.TestCase):
    def test_screen_and_module_factories_are_unambiguous(self):
        seen = set()
        for package in (ROOT / "packages").iterdir():
            if package.name == "Loom" or package.is_symlink():
                continue
            for file in (package / "Sources").rglob("*.swift"):
                if file.is_symlink():
                    continue
                source = file.read_text(encoding="utf-8")
                if "LoomScreenRegistry.register(" not in source:
                    continue
                seen.add(package.name)
                self.assertNotRegex(source, r"(?m)^\s*LoomScreenRegistry\.register\([^\n]*\)\s*\{\s*[\w, ]+\s+in\b", str(file))
        self.assertIn("SettingsUI", seen)
        hook = ROOT / "Telegram-Mac/packages-integration/hooks/LoomUpdatesInstall.swift"
        self.assertNotRegex(hook.read_text(), r"LoomModules\.fileResolver\(root:[^\n]*\)\s*\{\s*\w+,\s*\w+\s+in\b")
