"""CallsMediaHelper.xpc decodes remote call video (and remote Opus audio when that switch is on) outside the app.

Both editions embed it, its bundle id sits under the app's (NANOGRAM_BUNDLE_ID_CallsMediaHelper), its only entitlement
is the app sandbox, it is signed with the hardened runtime, and the client in packages/CallsMediaIsolation finds it by
the id it is built with instead of Telegram's `org.telegram.calls.RemoteVideo`.
"""
import fnmatch
import json
import plistlib
import re
import subprocess
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import editions  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]
PROJECT = ROOT / "Telegram.xcodeproj" / "project.pbxproj"
NANOGRAM_XCCONFIG = ROOT / "nanogram" / "Nanogram.xcconfig"
EDITION_XCCONFIGS = {edition: ROOT / "nanogram" / "editions" / f"{edition}.xcconfig" for edition in editions.EDITIONS}
CLIENT = ROOT / "packages" / "CallsMediaIsolation"
TARGET = "CallsMediaHelper"
PRODUCT = f"{TARGET}.xpc"
APP_TARGET = "Telegram"
TELEGRAM_SERVICE = "org.telegram.calls.RemoteVideo"
PER_TARGET_BUNDLE_ID = "$(NANOGRAM_BUNDLE_ID_$(TARGET_NAME):default=$(inherited))"
PER_TARGET_ENTITLEMENTS = "$(NANOGRAM_ENTITLEMENTS_$(TARGET_NAME):default=$(inherited))"
XPC_SERVICES_SUBFOLDER = "16"
CLIENT_SOURCE_SUFFIXES = (".mm", ".m", ".hpp", ".h", ".cpp", ".cc", ".swift")


def xcconfig(path):
    result = {}
    for line in path.read_text().splitlines():
        match = re.match(r"^\s*([A-Za-z0-9_]+(?:\[[^\]]*\])*)\s*=\s*(.*?)\s*$", line)
        if match:
            result[match.group(1)] = match.group(2)
    return result


def variants(settings, name):
    return {key: value for key, value in settings.items() if key == name or key.startswith(name + "[")}


def edition_settings(edition):
    path = EDITION_XCCONFIGS[edition]
    text = path.read_text()
    settings = {}
    if re.search(r'^#include "\.\./Nanogram\.xcconfig"$', text, re.M):
        settings.update(xcconfig(NANOGRAM_XCCONFIG))
    settings.update(xcconfig(path))
    return settings


def load_project():
    out = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(PROJECT)], capture_output=True, check=True).stdout
    return json.loads(out)["objects"]


def client_sources():
    for path in sorted(CLIENT.rglob("*")):
        relative = path.relative_to(CLIENT)
        if relative.parts[0] in ("tests", ".build") or not path.is_file() or path.suffix not in CLIENT_SOURCE_SUFFIXES:
            continue
        yield relative.as_posix(), path.read_text(errors="replace")


class ProjectTests(unittest.TestCase):
    """The helper target and how the app target embeds it (Telegram.xcodeproj; both editions build the same project)."""

    @classmethod
    def setUpClass(cls):
        cls.objects = load_project()
        targets = {value.get("name"): (key, value) for key, value in cls.objects.items() if value.get("isa") == "PBXNativeTarget"}
        cls.helper_id, cls.helper = targets[TARGET]
        cls.app_id, cls.app = targets[APP_TARGET]

    def configurations(self, target):
        configuration_list = self.objects[target["buildConfigurationList"]]
        return {self.objects[key]["name"]: self.objects[key]["buildSettings"] for key in configuration_list["buildConfigurations"]}

    def test_helper_is_an_xpc_service_product(self):
        self.assertEqual(self.helper["productType"], "com.apple.product-type.xpc-service")
        self.assertEqual(self.objects[self.helper["productReference"]]["path"], PRODUCT)
        for name, settings in self.configurations(self.helper).items():
            self.assertEqual(settings.get("PRODUCT_NAME"), "$(TARGET_NAME)", name)

    def test_app_builds_the_helper_first(self):
        dependencies = [self.objects[key] for key in self.app["dependencies"]]
        self.assertIn(self.helper_id, [dependency.get("target") for dependency in dependencies])

    def test_app_copies_the_helper_into_contents_xpcservices(self):
        phases = []
        for key in self.app["buildPhases"]:
            phase = self.objects[key]
            if phase.get("isa") != "PBXCopyFilesBuildPhase":
                continue
            refs = [self.objects[file].get("fileRef") for file in phase.get("files", [])]
            if self.helper["productReference"] in refs:
                phases.append(phase)
        self.assertEqual(len(phases), 1, f"{PRODUCT} is copied by {len(phases)} phases of the app target")
        phase = phases[0]
        self.assertEqual(phase["dstSubfolderSpec"], XPC_SERVICES_SUBFOLDER)
        self.assertEqual(phase["dstPath"], "$(CONTENTS_FOLDER_PATH)/XPCServices")
        self.assertEqual(phase["runOnlyForDeploymentPostprocessing"], "0", "the helper would only be embedded in archives")

    def test_helper_is_signed_with_the_hardened_runtime_in_every_configuration(self):
        configurations = self.configurations(self.helper)
        self.assertEqual(sorted(configurations), ["Debug", "Release"])
        for name, settings in configurations.items():
            self.assertEqual(settings.get("ENABLE_HARDENED_RUNTIME"), "YES", name)

    def test_helper_entitlements_are_the_app_sandbox_only(self):
        for name, settings in self.configurations(self.helper).items():
            path = ROOT / settings["CODE_SIGN_ENTITLEMENTS"]
            entitlements = plistlib.loads(path.read_bytes())
            self.assertIs(entitlements.get(editions.SANDBOX), True, name)
            forbidden = [key for key in entitlements if key.startswith(editions.DECODER_FORBIDDEN_PREFIXES)]
            self.assertEqual(forbidden, [], name)
            self.assertEqual(sorted(entitlements), [editions.SANDBOX], name)

    def test_info_plist_takes_the_bundle_id_from_the_build_settings(self):
        for name, settings in self.configurations(self.helper).items():
            info = plistlib.loads((ROOT / settings["INFOPLIST_FILE"]).read_bytes())
            self.assertEqual(info["CFBundleIdentifier"], "$(PRODUCT_BUNDLE_IDENTIFIER)", name)
            self.assertEqual(info["CFBundlePackageType"], "XPC!", name)
            self.assertEqual(info["XPCService"]["ServiceType"], "Application", name)


class EditionSettingsTests(unittest.TestCase):
    """What -xcconfig adds on top of the project for each edition (nanogram/Nanogram.xcconfig and nanogram/editions)."""

    def test_both_editions_include_the_shared_settings(self):
        for edition, path in EDITION_XCCONFIGS.items():
            self.assertRegex(path.read_text(), r'(?m)^#include "\.\./Nanogram\.xcconfig"$', edition)

    def test_bundle_id_is_the_app_id_plus_a_suffix(self):
        settings = xcconfig(NANOGRAM_XCCONFIG)
        app_id = settings["NANOGRAM_BUNDLE_ID_Telegram"]
        self.assertEqual(app_id, editions.BUNDLE_ID)
        helper_id = settings[f"NANOGRAM_BUNDLE_ID_{TARGET}"]
        self.assertTrue(helper_id.startswith(app_id + "."), helper_id)
        self.assertNotEqual(helper_id, TELEGRAM_SERVICE)
        self.assertEqual(settings["PRODUCT_BUNDLE_IDENTIFIER"], PER_TARGET_BUNDLE_ID)

    def test_no_edition_changes_the_bundle_id(self):
        shared = xcconfig(NANOGRAM_XCCONFIG)
        for edition in editions.EDITIONS:
            settings = edition_settings(edition)
            self.assertIn("PRODUCT_BUNDLE_IDENTIFIER", settings, edition)
            for key, value in variants(settings, "PRODUCT_BUNDLE_IDENTIFIER").items():
                self.assertEqual(value, PER_TARGET_BUNDLE_ID, f"{edition}: {key}")
            helper_ids = variants(settings, f"NANOGRAM_BUNDLE_ID_{TARGET}")
            self.assertIn(f"NANOGRAM_BUNDLE_ID_{TARGET}", helper_ids, edition)
            for key, value in helper_ids.items():
                self.assertEqual(value, shared[f"NANOGRAM_BUNDLE_ID_{TARGET}"], f"{edition}: {key}")

    def test_no_edition_excludes_the_helper(self):
        for edition in editions.EDITIONS:
            settings = edition_settings(edition)
            for name in ("EXCLUDED_SOURCE_FILE_NAMES", "NANOGRAM_EDITION_EXCLUDED_FILES"):
                for key, value in variants(settings, name).items():
                    patterns = [pattern for pattern in value.split() if fnmatch.fnmatchcase(PRODUCT, pattern)]
                    self.assertEqual(patterns, [], f"{edition}: {key}")

    def test_every_edition_keeps_the_helpers_own_sandbox_entitlements(self):
        for edition in editions.EDITIONS:
            settings = edition_settings(edition)
            for key, value in variants(settings, "CODE_SIGN_ENTITLEMENTS").items():
                self.assertEqual(value, PER_TARGET_ENTITLEMENTS, f"{edition}: {key}")
            for key, override in variants(settings, f"NANOGRAM_ENTITLEMENTS_{TARGET}").items():
                entitlements = plistlib.loads((ROOT / override).read_bytes())
                self.assertEqual(sorted(entitlements), [editions.SANDBOX], f"{edition}: {key}")
                self.assertIs(entitlements.get(editions.SANDBOX), True, f"{edition}: {key}")

    def test_no_edition_turns_the_hardened_runtime_off(self):
        for edition in editions.EDITIONS:
            for key, value in edition_settings(edition).items():
                if key.startswith("ENABLE_HARDENED_RUNTIME"):
                    self.assertEqual(value, "YES", f"{edition}: {key}")


class ClientServiceNameTests(unittest.TestCase):
    """The client connects to the helper by the bundle id it is built with, read from the embedded CallsMediaHelper.xpc
    at run time (our id is org.klaipher.Nanogram.CallsMedia, not Telegram's)."""

    def test_client_names_no_telegram_service(self):
        offenders = [name for name, text in client_sources() if TELEGRAM_SERVICE in text]
        self.assertEqual(offenders, [])

    def test_client_connects_to_no_literal_service_name(self):
        offenders = [name for name, text in client_sources() if re.search(r'xpc_connection_create\(\s*"', text)]
        self.assertEqual(offenders, [])

    def test_client_looks_for_the_product_the_app_embeds(self):
        self.assertTrue(any(f'"{PRODUCT}"' in text for _, text in client_sources()), f"no client source names {PRODUCT}")


class SwitchDefaultsTests(unittest.TestCase):
    """Stage 2 (2026-12-05): remote call video and remote Opus audio go to the helper unless CallsRemoteSoftwareVideo or
    CallsRemoteOpusAudio is false (the helper now gets the call's decoder trials, so it keeps our deep PLC and DRED). The
    client, the Nanogram Features switches and the Debug developer rows read the same keys with the same unset values."""

    VIDEO_KEY = "CallsRemoteSoftwareVideo"
    AUDIO_KEY = "CallsRemoteOpusAudio"

    def test_client_defaults(self):
        texts = "\n".join(text for _, text in client_sources())
        self.assertRegex(texts, rf'"{self.VIDEO_KEY}"\s*,\s*true\b')
        self.assertRegex(texts, rf'"{self.AUDIO_KEY}"\s*,\s*true\b')

    def test_each_client_switch_reads_its_own_key(self):
        sources = dict(client_sources())
        video = sources["remote/Proxy.mm"]
        audio = sources["audio/Proxy.mm"]
        self.assertRegex(video, r"bool enabled\(\)\s*\{\s*return helper::enabled\(helper::videoSwitch\);")
        self.assertRegex(audio, r"bool enabled\(\)\s*\{\s*return helper::enabled\(helper::audioSwitch\);")
        self.assertNotIn("audioSwitch", video)
        self.assertNotIn("videoSwitch", audio)

    def test_features_switch_is_the_video_key_on_by_default(self):
        source = (ROOT / "packages" / "CallVideoLayer" / "Sources" / "CallSystemDebugOptions.swift").read_text()
        self.assertIn(f'sandboxedVideoDefaultsKey = "{self.VIDEO_KEY}"', source)
        option = re.search(r"static let sandboxedVideo = (.*)$", source, re.M)
        self.assertIsNotNone(option)
        self.assertIn("defaultValue: true)", option.group(1))
        self.assertIn(".userFacing(", option.group(1))
        self.assertIn(".storedUnder(CallSystemDebugOptions.sandboxedVideoDefaultsKey)", option.group(1))

    def test_developer_screen_no_longer_carries_the_sandboxed_call_rows(self):
        # The rows live in Nanogram Features (MS-2); their defaults are pinned by the two features-switch tests.
        source = (ROOT / "packages" / "SettingsUI" / "Sources" / "SettingsUI" / "DeveloperLoomLibrary.swift").read_text()
        self.assertNotIn(self.VIDEO_KEY, source)
        self.assertNotIn(self.AUDIO_KEY, source)

    def test_features_switch_is_the_audio_key_on_by_default(self):
        source = (ROOT / "packages" / "CallVideoLayer" / "Sources" / "CallSystemDebugOptions.swift").read_text()
        self.assertIn(f'sandboxedAudioDefaultsKey = "{self.AUDIO_KEY}"', source)
        option = re.search(r"static let sandboxedAudio = (.*)$", source, re.M)
        self.assertIsNotNone(option)
        self.assertIn("defaultValue: true)", option.group(1))
        self.assertIn(".userFacing(", option.group(1))
        self.assertIn(".storedUnder(CallSystemDebugOptions.sandboxedAudioDefaultsKey)", option.group(1))


def built(edition):
    try:
        return editions.stashed_app("Debug", edition)
    except FileNotFoundError:
        return None


class BuiltHelperTests(unittest.TestCase):
    """The same rules on the apps `tg build --edition mas|direct` left in build-output/apps/ (skipped when absent)."""

    def check(self, edition):
        app = built(edition)
        if app is None:
            self.skipTest(f"build the {edition} edition first: tg build --edition {edition}")
        helper = app / "Contents" / "XPCServices" / PRODUCT
        self.assertTrue(helper.is_dir(), f"{edition} does not embed {PRODUCT}")
        info = plistlib.loads((helper / "Contents" / "Info.plist").read_bytes())
        self.assertTrue(info["CFBundleIdentifier"].startswith(editions.BUNDLE_ID + "."), info["CFBundleIdentifier"])
        entitlements = editions._entitlements(helper)
        self.assertIs(entitlements.get(editions.SANDBOX), True, edition)
        self.assertEqual([key for key in entitlements if key.startswith(editions.DECODER_FORBIDDEN_PREFIXES)], [], edition)
        self.assertTrue(editions._hardened_runtime(helper), f"{edition}: {PRODUCT} is not signed with the hardened runtime")

    def test_mas(self):
        self.check("mas")

    def test_direct(self):
        self.check("direct")


if __name__ == "__main__":
    unittest.main()
