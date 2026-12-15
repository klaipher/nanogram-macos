import plistlib
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools" / "dev"))

from nanogram import enhanced_security, release  # noqa: E402

XCCONFIG = ROOT / "nanogram" / "Nanogram.xcconfig"
EDITIONS = ROOT / "nanogram" / "editions"
ENTITLEMENTS = ROOT / "nanogram" / "entitlements"
HARDENED = "com.apple.security.hardened-process"
BASES = ("Nanogram-Direct", "Nanogram-MAS", "Nanogram-MAS-Development")


def settings(path):
    result = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        match = re.match(r"^([A-Za-z0-9_]+(?:\[[^\]]*\])*)\s*=\s*(.*)$", line)
        if match:
            result[match.group(1)] = match.group(2)
    return result


def entitlements(name):
    return plistlib.loads((ENTITLEMENTS / f"{name}.entitlements").read_bytes())


class CompilerHardeningTests(unittest.TestCase):
    def setUp(self):
        self.settings = settings(XCCONFIG)

    def test_zero_initialised_automatic_variables(self):
        self.assertIn("-ftrivial-auto-var-init=zero", self.settings["OTHER_CFLAGS"])
        self.assertIn("-ftrivial-auto-var-init=zero", self.settings["OTHER_CPLUSPLUSFLAGS"])

    def test_strong_stack_protector(self):
        self.assertIn("-fstack-protector-strong", self.settings["OTHER_CFLAGS"])
        self.assertIn("-fstack-protector-strong", self.settings["OTHER_CPLUSPLUSFLAGS"])

    def test_libcxx_fast_hardening(self):
        self.assertIn("_LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_FAST",
                      self.settings["GCC_PREPROCESSOR_DEFINITIONS[config=Release]"])
        self.assertNotIn("GCC_PREPROCESSOR_DEFINITIONS", self.settings)

    def test_settings_keep_what_targets_already_define(self):
        for key in ("OTHER_CFLAGS", "OTHER_CPLUSPLUSFLAGS", "GCC_PREPROCESSOR_DEFINITIONS[config=Release]"):
            self.assertTrue(self.settings[key].startswith("$(inherited)"), key)

    def test_ffmpeg_is_built_with_the_strong_stack_protector(self):
        script = (ROOT / "core-xprojects" / "ffmpeg" / "ffmpeg" / "build.sh").read_text()
        self.assertRegex(script, r'EXTRA_CFLAGS="[^"]*-fstack-protector-strong')

    def test_ffmpeg_has_the_native_av1_decoder_for_the_videotoolbox_hwaccel(self):
        script = (ROOT / "core-xprojects" / "ffmpeg" / "ffmpeg" / "build.sh").read_text()
        # The decoder list is the shared one (the core's ffmpeg-common-flags.sh, sourced by build.sh).
        shared = (ROOT / "submodules" / "telegram-ios" / "submodules" / "ffmpeg" / "Sources" / "FFMpeg"
                  / "ffmpeg-common-flags.sh").read_text()
        decoders = re.search(r"--enable-decoder=(\S+)", shared).group(1).rstrip("\\").split(",")
        self.assertIn("av1", decoders)
        self.assertIn("libdav1d", decoders)
        self.assertIn("av1_videotoolbox", re.search(r"--enable-hwaccel=(\S+)", script).group(1))


class DownloadFolderBookmarkTests(unittest.TestCase):
    def test_sandboxed_editions_can_keep_a_security_scoped_download_folder(self):
        for base in BASES:
            for suffix in ("", "-EnhancedSecurity"):
                name = base + suffix
                path = ENTITLEMENTS / f"{name}.entitlements"
                if not path.exists():
                    continue
                self.assertIs(entitlements(name).get("com.apple.security.files.bookmarks.app-scope"), True, name)

    def test_folder_picker_stores_a_bookmark(self):
        panels = (ROOT / "packages" / "FilePanels" / "Sources" / "FilePanels" / "FilePanels.swift").read_text()
        self.assertIn("bookmarkData(options: .withSecurityScope", panels)
        data_ui = (ROOT / "packages" / "DataUsageUI" / "Sources" / "DataUsageUI" / "DataAndStorageLoomLibrary.swift").read_text()
        # Since 13.5 the screen asks the file-panel hook and builds the security-scoped bookmark itself.
        self.assertIn("bookmarkData(options: .withSecurityScope", data_ui)
        self.assertIn("withUpdatedDownloadFolder(path, bookmark: bookmark)", data_ui)


class EnhancedSecurityTests(unittest.TestCase):
    def test_variants_are_the_base_plus_the_soft_mode_keys(self):
        for base in BASES:
            expected = dict(entitlements(base))
            expected.update(enhanced_security.SOFT_MODE_KEYS)
            self.assertEqual(entitlements(f"{base}-EnhancedSecurity"), expected, base)

    def test_soft_mode_keys(self):
        keys = enhanced_security.SOFT_MODE_KEYS
        self.assertIs(keys[HARDENED], True)
        self.assertEqual(keys[HARDENED + ".enhanced-security-version-string"], "1")
        self.assertIs(keys[HARDENED + ".checked-allocations"], True)
        self.assertIs(keys[HARDENED + ".checked-allocations.soft-mode"], True)
        self.assertNotIn(HARDENED + ".dyld-ro", keys)
        self.assertNotIn(HARDENED + ".platform-restrictions-string", keys)

    def test_the_default_entitlements_carry_none_of_it(self):
        for base in BASES + ("NanogramShare",):
            self.assertFalse([key for key in entitlements(base) if key.startswith(HARDENED)], base)

    def test_off_by_default_and_editions_follow_the_switch(self):
        base = settings(XCCONFIG)
        self.assertEqual(base["NANOGRAM_ENHANCED_SECURITY"], "$(NANOGRAM_ENHANCED_SECURITY_REQUEST:default=NO)")
        self.assertEqual(base["NANOGRAM_ENTITLEMENTS_SUFFIX_YES"], "-EnhancedSecurity")
        self.assertEqual(base["NANOGRAM_ENTITLEMENTS_SUFFIX_NO"], "")
        self.assertEqual(base["NANOGRAM_ENTITLEMENTS_SUFFIX"], "$(NANOGRAM_ENTITLEMENTS_SUFFIX_$(NANOGRAM_ENHANCED_SECURITY))")
        direct = settings(EDITIONS / "direct.xcconfig")
        self.assertEqual(direct["NANOGRAM_ENTITLEMENTS_Telegram"],
                         "nanogram/entitlements/Nanogram-Direct$(NANOGRAM_ENTITLEMENTS_SUFFIX).entitlements")
        mas = settings(EDITIONS / "mas.xcconfig")
        self.assertEqual(mas["NANOGRAM_MAS_ENTITLEMENTS"],
                         "nanogram/entitlements/Nanogram-MAS-Development$(NANOGRAM_ENTITLEMENTS_SUFFIX).entitlements")
        self.assertEqual(direct["NANOGRAM_ENTITLEMENTS_TelegramShare"], "nanogram/entitlements/NanogramShare.entitlements")

    def test_generator_output_matches_the_committed_files(self):
        for base in BASES:
            generated = enhanced_security.hardened_entitlements(ENTITLEMENTS / f"{base}.entitlements")
            self.assertEqual(generated, (ENTITLEMENTS / f"{base}-EnhancedSecurity.entitlements").read_bytes(), base)

    def test_release_uses_the_variant_only_when_asked(self):
        plain = release.distribution_entitlements("mas", enhanced_security=False)
        hardened = release.distribution_entitlements("mas", enhanced_security=True)
        self.assertEqual(plain, ENTITLEMENTS / "Nanogram-MAS.entitlements")
        self.assertEqual(hardened, ENTITLEMENTS / "Nanogram-MAS-EnhancedSecurity.entitlements")
        self.assertIsNone(release.distribution_entitlements("direct", enhanced_security=True))

    def test_release_settings_carry_the_request(self):
        self.assertNotIn("NANOGRAM_ENHANCED_SECURITY_REQUEST=YES", release.release_settings(environ={}))
        for value in ("1", "YES", "yes", "true"):
            self.assertIn("NANOGRAM_ENHANCED_SECURITY_REQUEST=YES",
                          release.release_settings(environ={"NANOGRAM_ENHANCED_SECURITY": value}), value)
        self.assertNotIn("NANOGRAM_ENHANCED_SECURITY_REQUEST=YES",
                         release.release_settings(environ={"NANOGRAM_ENHANCED_SECURITY": "0"}))


if __name__ == "__main__":
    unittest.main()


class EmbeddedBundleVersionTests(unittest.TestCase):
    """The decoder service must follow the app's version; upstream version bumps never touch it."""

    def test_every_marketing_version_in_the_project_is_the_same(self):
        text = (ROOT / "Telegram.xcodeproj" / "project.pbxproj").read_text()
        self.assertEqual(len(set(re.findall(r"MARKETING_VERSION = ([0-9.]+);", text))), 1)
        self.assertEqual(len(set(re.findall(r"CURRENT_PROJECT_VERSION = ([0-9.]+);", text))), 1)

    def test_decoder_info_plist_takes_both_versions_from_build_settings(self):
        info = plistlib.loads((ROOT / "NanogramDecoderService" / "Info.plist").read_bytes())
        self.assertEqual(info["CFBundleShortVersionString"], "$(MARKETING_VERSION)")
        self.assertEqual(info["CFBundleVersion"], "$(CURRENT_PROJECT_VERSION)")

    def test_a_pinned_embedded_version_is_reported(self):
        from nanogram import editions
        facts = editions.AppFacts(bundle_id="", source="", sparkle_embedded=False, sparkle_symbols=[], entitlements={},
                                  hardened_runtime=True, info={"CFBundleShortVersionString": "13.2.0"},
                                  embedded_versions={"NanogramDecoder.xpc": "13.1.0", "Share.appex": "13.2.0"})
        problems = editions._check_embedded_versions(facts)
        self.assertEqual(len(problems), 1)
        self.assertIn("NanogramDecoder.xpc", problems[0])
