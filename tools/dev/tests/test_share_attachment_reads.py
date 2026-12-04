"""The Share extension maps shared files instead of reading them into memory (2de7059a, port of iOS 33ff44fb).

A whole-file read put a shared 400 MB video at +839 MB of footprint; a mapped read stays under 4 MB, and the multipart
upload copies one part at a time. The 13.3.0 merge took upstream's prepareMedia, which reads every shared file with
`Data(contentsOf:)` again. Still images stay on upstream's isolated decode (ImageDecodeService), never ImageIO or
NSImage in the extension.
"""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SELECT = config.ROOT / "TelegramShare" / "SESelectController.swift"
MEDIA = config.ROOT / "packages" / "FoundationUtils" / "Sources" / "FoundationUtils" / "ShareAttachmentMedia.swift"


def function_body(text, signature):
    start = text.index(signature)
    opening = text.index("{", start)
    depth = 0
    for index in range(opening, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[opening:index + 1]
    raise AssertionError(f"unbalanced braces after {signature}")


class ShareAttachmentReadTests(unittest.TestCase):
    def setUp(self):
        self.text = SELECT.read_text(encoding="utf-8")
        self.prepare = function_body(self.text, "private func prepareMedia(")

    def test_shared_files_are_never_read_whole(self):
        offenders = [f"{SELECT.name}:{number}" for number, line in enumerate(self.text.splitlines(), 1)
                     if re.search(r"\b(NS)?Data\(contentsOf", line)]
        self.assertEqual(offenders, [], "read shared files with ShareAttachmentMedia.fileData(at:), which maps them")

    def test_prepare_media_reads_a_path_through_the_mapped_reader(self):
        self.assertIn("ShareAttachmentMedia.fileData(at:", self.prepare)

    def test_the_mapped_reader_maps(self):
        body = function_body(MEDIA.read_text(encoding="utf-8"), "public static func fileData(at url: URL)")
        self.assertIn(".alwaysMapped", body)

    def test_images_stay_on_the_isolated_decoder(self):
        self.assertIn("remoteImageSourceCreateWithData(", self.prepare)
        self.assertIn("remoteImageSourceCreateThumbnailAtIndex(", self.prepare)
        for local in ("NSImage(data:", "CGImageSourceCreateWithData(", "CGImageSourceCreateWithURL(", "CGImageSourceCreateThumbnailAtIndex("):
            self.assertNotIn(local, self.prepare, local)

    def test_image_providers_are_not_turned_into_tiff(self):
        self.assertNotIn("tiffRepresentation", self.text)

    def test_prepare_media_has_no_comments_or_force_unwraps(self):
        self.assertNotIn("//", self.prepare)
        self.assertIsNone(re.search(r"\w!(?![=])", self.prepare))


if __name__ == "__main__":
    unittest.main()
