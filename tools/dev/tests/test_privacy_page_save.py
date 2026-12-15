"""The privacy pages send only what changed, and the Calls page still sends the peer-to-peer rule (.voiceCallsP2P)
that the server needs. Both live in the Loom privacy libraries since 13.4.0."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SETTINGS_UI = config.ROOT / "packages" / "SettingsUI" / "Sources" / "SettingsUI"


class PrivacyPageSaveTests(unittest.TestCase):
    def test_a_saved_page_merges_the_p2p_rule_and_the_global_settings(self):
        source = (SETTINGS_UI / "PrivacySecurityLoomLibrary.swift").read_text(encoding="utf-8")
        self.assertIn("if kind.updatesP2P, let p2p {\n                            value.voiceCallsP2P = p2p", source)
        self.assertIn("value.globalSettings = globalSettings ?? value.globalSettings", source)
        self.assertIn("kind.callSettings ? info.voiceCallsP2P : nil", source)

    def test_the_calls_page_sends_the_p2p_rule_only_when_it_changed(self):
        source = (SETTINGS_UI / "SelectivePrivacyLoomLibrary.swift").read_text(encoding="utf-8")
        self.assertIn("let sendsCallSettings = kind == .voiceCalls && callSettingsChanged && callSettings != nil", source)
        self.assertIn("if sendsCallSettings, let callSettings {", source)
        self.assertIn("updateSelectiveAccountPrivacySettings(type: .voiceCallsP2P, settings: callSettings)", source)
        self.assertIn("if settingsChanged || sendsCallSettings || phoneDiscoveryChanged || globalSettingsChanged {", source)


if __name__ == "__main__":
    unittest.main()
