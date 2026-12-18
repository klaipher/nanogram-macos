from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[3]
OCR = ROOT / "packages/OCR/Sources/ocr.mm"


class PassportLifetimeTests(unittest.TestCase):
    def test_public_entry_stays_available_without_unreferenced_corner_detection(self):
        source = OCR.read_text()
        header = (ROOT / "packages/OCR/PublicHeaders/ocr/ocr.h").read_text()
        self.assertIn("recognizeMRZ(", header)
        self.assertIn("recognizeMRZ(", source)
        self.assertNotIn("findCornerPoints(", source)
        self.assertNotIn("detectLines(", source)

    def test_scratch_buffers_and_snapshots_have_owners(self):
        source = OCR.read_text()
        binarize = source.split("binarizeAndFindCharacters(", 1)[1].split("performRecognition(", 1)[0]
        recognition = source.split("performRecognition(", 1)[1].split("recognizeMRZ(", 1)[0]
        entry = source.split("recognizeMRZ(", 1)[1]
        for stage in (binarize, recognition):
            self.assertGreater(stage.rfind("free(bitmapPixels)"), stage.rfind("bitmapPixels["))
            self.assertGreater(stage.rfind("free(bitmapPixels)"), stage.rfind("bitmapPixels +"))
        self.assertGreater(binarize.rfind("free(outPixels)"), binarize.rfind("outPixels["))
        self.assertGreater(entry.rfind("CGImageRelease(charsImageRef)"), entry.rfind("performRecognition(charsImageRef"))
        self.assertGreater(entry.rfind("CGImageRelease(binaryImage)"), entry.rfind("CGImageCreateWithImageInRect(binaryImage"))
