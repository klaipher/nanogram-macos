"""The Mac App Store edition leaves out the private AppKit calls that Telegram keeps out of its own store build.

Nanogram's store archive sets NANOGRAM_MAS, never APP_STORE (release.py passes `NANOGRAM STABLE NANOGRAM_MAS`), so a
bare `#if !APP_STORE` still compiles a private selector into the store binary. Telegram for macOS 13.3.0 added two such
sites; they pair the two conditions, as the Sparkle gates do.
"""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT
SITES = {
    "packages/LoomNative/Sources/LoomNative/Controls/LiquidGlassView.swift": 'NSSelectorFromString("_setWantsToHostAutolayoutEngine:")',
    "packages/GalleryUI/Sources/GalleryUI/GalleryPageController.swift": "@objc(_updateTemplateImageCache)",
}
PRIVATE_SELECTOR = re.compile(r'NSSelectorFromString\("_|Selector\(\("_|@objc\(_')


def enclosing_conditions(lines, index):
    conditions = []
    depth = 0
    for line in reversed(lines[:index]):
        stripped = line.strip()
        if stripped.startswith("#endif"):
            depth += 1
        elif stripped.startswith("#if"):
            if depth == 0:
                conditions.append(stripped[3:].strip())
            else:
                depth -= 1
        elif stripped.startswith("#elseif") and depth == 0:
            conditions.append(stripped[7:].strip())
        elif stripped.startswith("#else") and depth == 0:
            conditions.append("#else")
    return conditions


def excludes_both_stores(condition):
    return "!APP_STORE" in condition and "!NANOGRAM_MAS" in condition


def swift_sources():
    for top in ("packages", "Telegram-Mac", "TelegramShare"):
        base = ROOT / top
        if not base.exists():
            continue
        for path in base.rglob("*.swift"):
            parts = path.relative_to(ROOT).parts
            if ".build" in parts or "Tests" in parts or not path.is_file():
                continue
            yield path


class MASPrivateAppKitTests(unittest.TestCase):
    def test_telegram_store_only_private_calls_are_also_left_out_of_our_store_edition(self):
        for relative, needle in SITES.items():
            lines = (ROOT / relative).read_text(encoding="utf-8").splitlines()
            indices = [index for index, line in enumerate(lines) if needle in line]
            self.assertEqual(len(indices), 1, f"{relative}: {needle}")
            conditions = enclosing_conditions(lines, indices[0])
            self.assertTrue(any(excludes_both_stores(condition) for condition in conditions), f"{relative}: {conditions}")

    def test_no_private_selector_is_gated_on_app_store_alone(self):
        offenders = []
        for path in swift_sources():
            text = path.read_text(errors="replace")
            if "APP_STORE" not in text or not PRIVATE_SELECTOR.search(text):
                continue
            lines = text.splitlines()
            for index, line in enumerate(lines):
                if not PRIVATE_SELECTOR.search(line):
                    continue
                conditions = enclosing_conditions(lines, index)
                store_gates = [condition for condition in conditions if "APP_STORE" in condition]
                if store_gates and not any(excludes_both_stores(condition) for condition in store_gates):
                    offenders.append(f"{path.relative_to(ROOT).as_posix()}:{index + 1}")
        self.assertEqual(offenders, [], "use #if !APP_STORE && !NANOGRAM_MAS for private AppKit calls")


if __name__ == "__main__":
    unittest.main()
