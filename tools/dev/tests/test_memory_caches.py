"""Chat-open memory growth (r1215 M-01): the star icon is cached by scale and content filter, the Loom editor catalog is not scanned at launch."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


class MemoryCacheTests(unittest.TestCase):
    def test_the_star_icon_is_cached_by_scale_and_content_filter_not_by_the_identity_of_a_hook_image(self):
        source = text("packages/ChatUI/Sources/ChatUI/ChatLoomDrawnReactions.swift")
        body = source[source.index("private static func starImage()"):][:400]
        self.assertIn("cached.scale == scale, cached.filter == filter", body)
        self.assertIn("let filter = theme.contentFilter", body)
        self.assertNotIn("ObjectIdentifier(icon)", body)

    def test_the_loom_editor_catalog_is_not_scanned_at_launch(self):
        source = text("Telegram-Mac/packages-integration/hooks/LoomEditorInstall.swift")
        install = source[source.index("static func install()"):source.index("private static let baselineRequest")]
        self.assertNotIn("bundledSources", install)
        self.assertNotRegex(install, r"#else\s+if bundledSources")
        for name in ("static var screenSources", "private static var screenNotes"):
            part = source[source.index(name):][:200]
            self.assertIn("loadBaselineIfNeeded()", part, name)


if __name__ == "__main__":
    unittest.main()
