"""Chat open reuses the emoticon presentation and does not read Loom screen files on the main thread (r1215 IO-02, IO-05)."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


class ChatOpenCacheTests(unittest.TestCase):
    def test_the_emoticon_presentation_is_shared_between_chat_controllers(self):
        source = text("packages/ChatUI/Sources/ChatUI/ChatController.swift")
        body = source[source.index("private func chatPresentation(_ base: TelegramPresentationTheme, withEmoticonThemes"):]
        body = body[:body.index("private func chatPresentation(_ base: TelegramPresentationTheme, withWallpaper")]
        self.assertIn("sharedEmoticonPresentation?.result(", body)
        self.assertIn("sharedEmoticonPresentation = entry", body)
        self.assertIn("sharedEmoticonPresentationLock.lock()", body)

    def test_embedded_screens_export_the_default_file_once_and_off_main(self):
        embedded = text("packages/InputDataUI/Sources/InputDataUI/LoomEmbeddedScreen.swift")
        self.assertIn("LoomDefaultExportGate.shared.exportOnce(id: id)", embedded)
        self.assertNotIn("resolver.directory != nil, let text = source.bundledSource", embedded)
        controller = text("packages/InputDataUI/Sources/InputDataUI/LoomScreenController.swift")
        self.assertIn("LoomDefaultExportGate.shared.exportOnce(id: id)", controller)
        self.assertNotIn("exportedDefaults", controller)
        gate = text("packages/InputDataUI/Sources/InputDataUI/LoomDefaultExportGate.swift")
        self.assertIn("queue.async(execute: work)", gate)


if __name__ == "__main__":
    unittest.main()
