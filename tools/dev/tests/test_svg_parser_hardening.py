"""The Mac's own nanosvg copy (packages/Svg) keeps the upstream nanosvg security fixes (2026-12-06).

DocumentXPC feeds it remote wallpaper patterns and favicons. Telegram for macOS still ships the 2019 copy
(memononen/nanosvg 3e2a632c), so an upstream merge that takes their file brings back CVE-2019-1000032 and the
#178/#179/#185 hangs. Pure Python: it reads the source, nothing is compiled.
"""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SOURCES = config.ROOT / "packages/Svg/Sources"


def function(text, signature):
    start = text.index(signature)
    body = text.index("\n}\n", start)
    return text[start:body + 3]


class NanosvgHardeningTests(unittest.TestCase):
    def setUp(self):
        self.text = (SOURCES / "nanosvg.h").read_text()

    def test_rgb_colors_are_read_without_an_unbounded_string_scan(self):
        rgb = function(self.text, "static unsigned int nsvg__parseColorRGB(const char* str)")
        self.assertNotRegex(rgb, r"%\[")
        self.assertNotIn("char s1[", rgb)
        self.assertIn('"rgb(%u, %u, %u)"', rgb)
        hex_color = function(self.text, "static unsigned int nsvg__parseColorHex(const char* str)")
        self.assertIn('"#%2x%2x%2x"', hex_color)

    def test_url_references_stop_at_the_end_of_the_string(self):
        url = function(self.text, "static void nsvg__parseUrl(char* id, const char* str)")
        self.assertIn("while (i < 63 && *str && *str != ')')", url)

    def test_gradient_references_cannot_loop(self):
        find = function(self.text, "static NSVGgradientData* nsvg__findGradientData(NSVGparser* p, const char* id)")
        self.assertIn("if (id == NULL || *id == '\\0')", find)
        create = function(self.text, "static NSVGgradient* nsvg__createGradient(")
        self.assertIn("if (nextRef == ref) break;", create)
        self.assertIn("if (refIter > 32) break;", create)

    def test_transforms_always_advance(self):
        transform = function(self.text, "static void nsvg__parseTransform(float* xform, const char* str)")
        self.assertNotRegex(transform, r"str \+= nsvg__parse")
        self.assertIn("if (len != 0)", transform)

    def test_paths_need_a_move_to_and_known_commands(self):
        path = function(self.text, "static void nsvg__parsePath(NSVGparser* p, const char** attr)")
        self.assertIn("cmd != '\\0' && nsvg__isCoordinate(item)", path)
        self.assertIn("} else if (initPoint == 0) {", path)
        self.assertIn("if (rargs == -1) {", path)
        self.assertNotIn("nsvg__isnum", self.text)
        coordinate = function(self.text, "static int nsvg__isCoordinate(const char* s)")
        self.assertIn("*s == '.'", coordinate)
        cubic = function(self.text, "static void nsvg__cubicBezTo(")
        self.assertIn("if (p->npts > 0)", cubic)

    def test_arcs_do_not_divide_by_zero(self):
        arc = function(self.text, "static void nsvg__pathArcTo(")
        self.assertNotIn("/ sinf(hda));", arc)
        self.assertIn("if ((hda < 1e-3f) && (hda > -1e-3f))", arc)

    def test_telegram_patches_and_the_allocation_limit_stay(self):
        self.assertIn("p->allocationFailed = 1;", self.text)
        self.assertIn("/*if (closed)", self.text)
        self.assertIn("realloc(grad->stops, sizeof(NSVGgradientStop)*(grad->nstops + 1))", self.text)
        self.assertGreaterEqual(len(re.findall(r"nsvg__parseAttribs\(p, attr\);", self.text)), 7)
        wrapper = (SOURCES / "nanosvg.c").read_text()
        self.assertIn("#define malloc SvgLimitedMalloc", wrapper)
        self.assertIn("#define realloc SvgLimitedRealloc", wrapper)


if __name__ == "__main__":
    unittest.main()
