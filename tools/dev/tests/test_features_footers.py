"""Nanogram Features footers come from the localisation table, and their English text is the text the options carry."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


def english_table():
    data = (ROOT / "Telegram-Mac/en.lproj/Localizable.strings").read_text(encoding="utf-16")
    return {m.group(1): m.group(2).replace('\\"', '"') for m in re.finditer(r'^"(Nanogram\.Features\.[^"]+)" = "((?:[^"\\]|\\.)*)";$', data, re.M)}


def swift_sources():
    for base in ("packages", "Telegram-Mac"):
        for path in (ROOT / base).rglob("*.swift"):
            if "Tests" in path.parts or path.name.startswith("Strings+") or not path.is_file():
                continue
            yield path.read_text(encoding="utf-8", errors="ignore")


class FeaturesFootersTests(unittest.TestCase):
    def setUp(self):
        self.footers = text("packages/SettingsUI/Sources/SettingsUI/NanogramFeatureFooters.swift")
        self.table = english_table()
        self.generated = text("packages/SettingsUI/Sources/SettingsUI/Strings+SettingsUI.swift")

    def test_every_footer_accessor_is_generated_and_has_an_english_entry(self):
        accessors = re.findall(r'"([A-Za-z.]+)": \{ L\.nanogram\.(\w+) \}', self.footers)
        self.assertGreaterEqual(len(accessors), 12)
        for option_id, accessor in accessors:
            self.assertIn("static var %s: String" % accessor, self.generated, option_id)
        keys = re.findall(r'static var (features\w+): String \{ Localization\.translate\(key: "([^"]+)"', self.generated)
        self.assertEqual({k for _, k in keys}, set(self.table))

    def test_the_english_footer_is_the_text_the_option_carries(self):
        sources = "\n".join(swift_sources())
        for key, english in self.table.items():
            if key.endswith("BotWidgetsFooter"):
                continue
            literal = english.replace('"', '\\"')
            self.assertIn(literal, sources, key)

    def test_the_screen_routes_footers_through_the_table_and_the_loom_file_has_no_english_footer(self):
        library = text("packages/SettingsUI/Sources/SettingsUI/NanogramOptionsLoomLibrary.swift")
        self.assertIn("NanogramFeatureFooters.text(for: option.id) ?? option.footnote", library)
        screen = text("packages/SettingsUI/Sources/SettingsUI/Loom/settings.nanogramfeatures.loom")
        self.assertNotRegex(screen, r'Footer\(text: "')
        self.assertIn('l10n("Nanogram.Features.BotWidgetsFooter")', screen)


if __name__ == "__main__":
    unittest.main()
