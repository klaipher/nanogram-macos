"""On-device speech (tinyasr, tinylid) is built from the copies the iOS core pins (shared-libraries.json), not from
a second checkout fetched at build time."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SCRIPT = config.ROOT / "scripts" / "build-on-device-speech.sh"


class OnDeviceSpeechSourcesTests(unittest.TestCase):
    def setUp(self):
        self.text = SCRIPT.read_text(encoding="utf-8")

    def test_no_build_time_fetch(self):
        self.assertNotIn("github.com", self.text)
        self.assertNotIn("git -C", self.text)

    def test_both_crates_come_from_the_core(self):
        self.assertIn('source="$root/submodules/telegram-ios/third-party/$1/$1"', self.text)
        self.assertIn("link_source tinyasr", self.text)
        self.assertIn("link_source tinylid", self.text)

    def test_a_pin_move_rebuilds_the_archive(self):
        self.assertIn("source_fingerprint tinyasr; source_fingerprint tinylid;", self.text)


class OnDeviceVoiceTranscriptionDefaultTests(unittest.TestCase):
    """iOS's Nanogram design: voice messages are transcribed on the device for every account (no Premium split);
    the server is used only when the user turns on-device transcription off for the account."""

    def test_on_device_is_the_default_for_everyone(self):
        models = (config.ROOT / "packages/OnDeviceSpeech/Sources/OnDeviceSpeech/SpeechModels.swift").read_text()
        self.assertIn("return key.flatMap { preferences.voiceOverrides[$0] } ?? true", models)
        self.assertNotIn("?? !isPremium", models)

    def test_the_settings_row_shows_the_same_default(self):
        settings = (config.ROOT / "packages/DataUsageUI/Sources/DataUsageUI/SpeechSettingsLoomLibrary.swift").read_text()
        self.assertIn('"voice": .bool(snapshot.voiceOverride ?? true)', settings)


class SpeechNativePrototypeTests(unittest.TestCase):
    """SpeechNative.h re-declares the tinyasr C functions; C symbols carry no types, so a stale argument list links
    and reads garbage. The count of arguments must match the version 7 header (session_new takes low_cpu)."""

    def test_session_new_takes_low_cpu(self):
        header = (config.ROOT / "packages/OnDeviceSpeech/Sources/SpeechNative/include/SpeechNative.h").read_text()
        line = next(l for l in header.splitlines() if "tinyasr_session_new" in l)
        self.assertEqual(line.count(",") + 1, 6, line)

    def test_every_prototype_matches_the_core_header(self):
        core = config.ROOT / "submodules/telegram-ios/third-party/tinyasr/tinyasr/include/tinyasr.h"
        if not core.exists():
            self.skipTest("the core submodule is not checked out")
        ours = self.prototypes((config.ROOT / "packages/OnDeviceSpeech/Sources/SpeechNative/include/SpeechNative.h").read_text())
        theirs = self.prototypes(core.read_text())
        self.assertTrue(ours)
        for name, signature in ours.items():
            self.assertEqual(signature, theirs.get(name), name)

    @staticmethod
    def normalised(parameter):
        parameter = re.sub(r"\(\s*\*\s*\w*\s*\)", "(*)", parameter)
        tokens = re.findall(r"\(\*\)|\w+|\*|\(|\)", parameter)
        words = [t for t in tokens if re.fullmatch(r"\w+", t) and t not in ("const", "struct", "unsigned", "signed")]
        if len(tokens) > 1 and re.fullmatch(r"\w+", tokens[-1]) and "(*)" not in tokens and (len(words) >= 2 or "*" in tokens[:-1]):
            tokens = tokens[:-1]
        return "".join(tokens)

    @classmethod
    def prototypes(cls, header):
        header = re.sub(r"/\*.*?\*/|//[^\n]*", "", header, flags=re.S)
        found = {}
        for match in re.finditer(r"^([A-Za-z_][\w\s\*]*?)\b(tinyasr_\w+)\s*\(([^;{}]*)\)\s*;", header, flags=re.M):
            if "typedef" in match.group(1):
                continue
            parameters = tuple(cls.normalised(" ".join(p.split())) for p in re.split(r",(?![^()]*\))", match.group(3)) if " ".join(p.split()) not in ("", "void"))
            found[match.group(2)] = ("".join(re.findall(r"\w+|\*", match.group(1))), parameters)
        return found


if __name__ == "__main__":
    unittest.main()
