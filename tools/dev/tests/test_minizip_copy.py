"""submodules/minizip is zlib v1.4 contrib/minizip (99623ef7), not the 2010 minizip 1.1 copy (2026-12-06).

The old copy lacked the CVE-2023-45853 length checks in zipOpenNewFileInZip4_64. Telegram for macOS still ships it,
so an upstream merge that takes their files brings it back. v1.4's skipset.h cannot be a public header (it needs
set_key_t first), so the public headers live in Sources/include. Pure Python: nothing is compiled.
"""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

MINIZIP = config.ROOT / "submodules/minizip"
SOURCES = MINIZIP / "Sources"
ZIP_SWIFT = config.ROOT / "submodules/Zip/Sources/Zip.swift"


class MinizipCopyTests(unittest.TestCase):
    def test_public_headers_are_the_api_only(self):
        public = {path.name for path in (SOURCES / "include").iterdir()}
        self.assertEqual(public, {"zip.h", "unzip.h", "ioapi.h", "ints.h"})
        for private in ("skipset.h", "crypt.h"):
            self.assertTrue((SOURCES / private).is_file(), private)
        self.assertEqual(sorted(path.name for path in SOURCES.glob("*.c")), ["ioapi.c", "unzip.c", "zip.c"])

    def test_package_uses_the_include_directory_and_the_sdk_zlib(self):
        manifest = (MINIZIP / "Package.swift").read_text()
        self.assertIn('publicHeadersPath: "include"', manifest)
        self.assertIn('.headerSearchPath("include")', manifest)
        self.assertIn('.linkedLibrary("z")', manifest)
        for header in ("zip.h", "unzip.h", "ioapi.h"):
            self.assertRegex((SOURCES / "include" / header).read_text(), r'#include "zlib.h"')
        self.assertFalse((SOURCES / "zlib.h").exists())

    def test_zip_rejects_oversized_names_comments_and_extra_fields(self):
        zip_c = (SOURCES / "zip.c").read_text()
        self.assertIn("if ((filename!=NULL) && (strlen(filename)>0xffff))", zip_c)
        self.assertIn("if ((comment!=NULL) && (strlen(comment)>0xffff))", zip_c)
        self.assertIn("(size_extrafield_global>0xffffu)", zip_c)

    def test_zip_swift_fills_the_int_date_fields(self):
        header = (SOURCES / "include" / "zip.h").read_text()
        self.assertRegex(header, r"typedef struct tm_zip_s\s*\{\s*int tm_sec;")
        swift = ZIP_SWIFT.read_text()
        assignments = re.findall(r"zipInfo\.tmz_date\.tm_\w+ = (\w+)\(", swift)
        self.assertEqual(len(assignments), 12)
        self.assertEqual(set(assignments), {"Int32"})
        self.assertNotRegex(swift, r"tmz_date\.tm_\w+ = Int32\((?!clamping:)")
        self.assertNotRegex(swift, r"tmz_date\.tm_\w+ = .*!")


if __name__ == "__main__":
    unittest.main()
