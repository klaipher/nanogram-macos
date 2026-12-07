"""Guards for the modules work of the 13.4.0 sync: tinylid in the live captions XPC library, the file-only language model path, the plugin proxy route start."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


class ModulesGuardTests(unittest.TestCase):
    def test_the_tinyasr_library_carries_tinylid(self):
        script = text("core-xprojects/tinyasr/build.sh")
        self.assertIn("third-party/speech-native", script)
        self.assertIn("tinylid/tinylid", script)
        self.assertIn("_tinylid_predict", script)
        crate = text("third-party/speech-native/Cargo.toml")
        self.assertIn("tinyasr", crate)
        self.assertIn("tinylid", crate)

    def test_the_app_process_does_not_load_the_language_model_for_its_file(self):
        source = text("packages/OnDeviceSpeech/Sources/OnDeviceSpeech/SpeechModels.swift")
        start = source.index("public func languageIDFile")
        body = source[start:source.index("private var available", start)]
        self.assertNotIn("asset(", body)
        self.assertNotIn("readInstalled", body)
        self.assertIn("installedURL(SpeechModelKeys.lid)", body)

    def test_the_language_client_sends_the_first_window_samples(self):
        source = text("packages/LiveCaptions/Sources/LiveCaptions/LiveCaptionsLanguageClient.swift")
        self.assertIn("samples.prefix(LiveCaptionsXPCInterface.maximumLanguageSamples)", source)
        self.assertNotIn("samples.suffix(", source)

    def test_the_plugin_proxy_route_is_blocked_until_the_proxy_settings_arrive(self):
        source = text("Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift")
        blocked = source.index("LoomPluginProxyRoute.set(.blocked)")
        self.assertLess(blocked, source.index("proxyDisposable.set((context.sharedContext.accountManager.sharedData"))
        self.assertIn("username?.isEmpty ?? true, password?.isEmpty ?? true", source)


if __name__ == "__main__":
    unittest.main()
