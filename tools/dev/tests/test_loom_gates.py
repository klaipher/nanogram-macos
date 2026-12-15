"""Loom screen updates and agent-written plugin installs follow the loom.remoteContent opt-in, and Loom Developer, including its demo download, is as upstream in both editions."""
import re
import sys
import json
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

ROOT = config.ROOT


def text(path):
    return (ROOT / path).read_text(encoding="utf-8")


class LoomRuntimeDownloadGateTests(unittest.TestCase):
    def test_the_screen_updater_is_off_by_default_under_nanogram_with_an_opt_in(self):
        source = text("Telegram-Mac/packages-integration/hooks/LoomUpdatesInstall.swift")
        body = source[source.index("func loomUpdatesConfiguration"):]
        self.assertRegex(body[:200], r"guard loomRemoteContentEnabled\(\) else \{ return nil \}")
        self.assertRegex(source, r"#elseif NANOGRAM\s+return NanogramDebugSettings\.shared\.bool\(loomRemoteContentOptionId\)")
        self.assertRegex(source, r"#if APP_STORE \|\| NANOGRAM\s+if #available\(macOS 10\.15, \*\) \{\s+return \(try\? Curve25519")
        self.assertRegex(source, r"#if NANOGRAM\s+var key: String\? = telegramLoomUpdatesPublicKey")
        self.assertNotIn("SignedUpdateFeed.productionPublicKey", source)
        app = text("Telegram-Mac/app/AppDelegate.swift")
        self.assertRegex(app, r"id: loomRemoteContentOptionId[^\n]*defaultValue: false")
        plugins = text("Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift")
        self.assertRegex(plugins, r"guard MessageWidgetsSwitch\.isEnabled else \{ return \}\s+guard loomRemoteContentEnabled\(\) else \{\s+showModalText")
        tool = plugins[plugins.index("static func addonTool"):][:700]
        for name in ["addon_apply", "addon_rollback", "addon_edit_installed"]:
            self.assertIn(name, tool)
        self.assertIn("!loomRemoteContentEnabled()", tool)
        self.assertRegex(source, r"#if NANOGRAM_MAS\s+return false\s+#elseif NANOGRAM")

    def test_the_plugin_repository_follows_the_opt_in(self):
        plugins = text("Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift")
        self.assertIn("loomRemoteContentEnabled() ? Bundle.main.object(forInfoDictionaryKey: \"LoomPluginRepositoryURL\")", plugins)

    def test_the_demo_download_is_as_upstream(self):
        runner = text("packages/AssistantStudio/Sources/AssistantStudio/LoomDeveloperDemos.swift")
        self.assertNotIn("NANOGRAM", runner)
        library = text("packages/SettingsUI/Sources/SettingsUI/LoomDeveloperLoomLibrary.swift")
        self.assertNotIn("NANOGRAM", library)
        self.assertNotIn("NANOGRAM", text("Telegram-Mac/packages-integration/hooks/LoomDemoInstall.swift"))

    def test_the_plugin_network_follows_the_in_app_proxy(self):
        network = text("packages/LoomPlugins/Sources/LoomPlugins/PluginNetwork.swift")
        self.assertIn("config.connectionProxyDictionary = route.connectionProxyDictionary", network)
        self.assertIn("route == .blocked", network)
        self.assertIn("LoomPluginProxyRoute.set(route)", text("Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift"))
        self.assertIn("username?.isEmpty ?? true, password?.isEmpty ?? true", text("Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift"))

    def test_the_assistant_widget_gates_follow_the_switch(self):
        source = text("packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift")
        for name in ["func loomGate", "func loomWidget", "func installLoomWidget"]:
            body = source[source.index(name):][:600]
            self.assertIn("MessageWidgetsSwitch.isEnabled", body, name)
        self.assertIn("MessageWidgetsSwitch.didChangeNotification", source)

    def test_no_stamp_or_repository_is_configured(self):
        plist = text("Telegram-Mac/Info.plist")
        self.assertNotIn("TGLoomABI", plist)
        self.assertNotIn("TGLoomFlavour", plist)
        for path in list((ROOT / "nanogram").rglob("*.xcconfig")):
            content = path.read_text(encoding="utf-8")
            self.assertNotRegex(content, r"LOOM_PLUGIN_(REPOSITORY_URL|PUBLISHER_KEY)\s*=\s*\S", str(path))


class LoomStoreEditionTests(unittest.TestCase):
    def test_app_target_loom_developer_gates_are_as_upstream_in_both_editions(self):
        for path in ["Telegram-Mac/app/main.swift", "Telegram-Mac/packages-integration/hooks/LoomEditorInstall.swift",
                     "Telegram-Mac/packages-integration/hooks/LoomPluginsInstall.swift"]:
            source = text(path)
            self.assertNotRegex(source, r"#if[^\n]*APP_STORE[^\n]*NANOGRAM_MAS", path)
        self.assertRegex(text("Telegram-Mac/app/main.swift"), r"#if !APP_STORE\s+import SettingsUI\s+LoomDeveloperMCPLaunch\.runIfRequested\(\)")

    def test_the_auth_update_hook_has_no_sparkle_in_the_store_edition(self):
        source = text("Telegram-Mac/packages-integration/hooks/AuthUIHooksInstall.swift")
        self.assertIn("#elseif !NANOGRAM_MAS\nimport Sparkle", source)
        self.assertIn("#elseif NANOGRAM_MAS\n        return nil", source)


class DictatorAssetKeyTests(unittest.TestCase):
    CANDIDATES = (
        # Upstream's Dictator submodule (13.5 moved LocalAgent out of packages/) and the earlier in-tree copy.
        "tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/DictatorAssets.swift",
        "packages/LocalAgent/Sources/LocalAgent/DictatorAssets.swift",
    )

    def test_dictator_assets_verify_with_the_dictator_key_not_the_sparkle_key(self):
        found = [path for path in self.CANDIDATES if (config.ROOT / path).is_file()]
        if not found:
            self.skipTest("tools/agent-harness (Dictator) is not checked out; the Nanogram fork branch must carry TGDictatorAssetPublicKey")
        src = text(found[0])
        self.assertIn('forInfoDictionaryKey: "TGDictatorAssetPublicKey"', src)
        self.assertNotIn('"SUPublicEDKey"', src)


class NanogramOptionsAreSensitiveTests(unittest.TestCase):
    def test_library_is_sensitive(self):
        catalog = json.loads(text("packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json"))
        library = next(item for item in catalog if item.get("name") == "nanogramOptions")
        self.assertEqual(library.get("sensitive"), "security")


if __name__ == "__main__":
    unittest.main()
