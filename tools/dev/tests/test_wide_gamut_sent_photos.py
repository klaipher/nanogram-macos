""""Keep wide-gamut colour in sent photos" reaches photos sent from files again.

The switch only tells Mozjpeg to keep a wide-gamut source's ICC profile. Since 13.3.0 the sender's thumbnail comes from
ImageDecodeService, which returns sRGB pixels unless the request asks to preserve the source colour space, so Mozjpeg
never saw Display P3. With the switch on, the sender asks for the source colour space and depth, and falls back to the
ordinary sRGB thumbnail for a float (extended-range) result that an 8-bit JPEG cannot carry.
Behaviour: packages/ChatHistoryModel/Tests/ChatHistoryModelTests/SentPhotoThumbnailTests.swift.
"""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT
SENDER = ROOT / "packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift"
THUMBNAIL = ROOT / "packages/ChatHistoryModel/Sources/ChatHistoryModel/SentPhotoThumbnail.swift"
APP_DELEGATE = ROOT / "Telegram-Mac/app/AppDelegate.swift"


class WideGamutSentPhotoTests(unittest.TestCase):
    def test_the_sender_asks_for_the_wide_gamut_thumbnail_before_compressing(self):
        text = SENDER.read_text(encoding="utf-8")
        start = text.index('mimeType.hasPrefix("image/") && !mimeType.hasSuffix("gif")')
        branch = text[start:text.index("compressImageToJPEG(image", start)]
        self.assertIn("SentPhotoThumbnail.wideGamutImage(data: imageData", branch)
        self.assertIn("?? remoteImageSourceCreateThumbnailAtIndex(imageSource", branch)

    def test_the_request_preserves_colour_space_and_depth_only_with_the_switch_on(self):
        text = THUMBNAIL.read_text(encoding="utf-8")
        self.assertIn("jpegPreservesWideGamut()", text)
        self.assertIn("preservingSourceColorSpace: true", text)
        self.assertIn("preservingSourceBitDepth: true", text)
        self.assertIn("!image.bitmapInfo.contains(.floatComponents)", text)
        self.assertNotIn("//", text)
        self.assertIsNone(re.search(r"\w!(?![=])", text))

    def test_the_switch_still_drives_mozjpeg(self):
        self.assertIn('setJPEGPreservesWideGamut(settings.bool("media.jpegWideGamut"))', APP_DELEGATE.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
