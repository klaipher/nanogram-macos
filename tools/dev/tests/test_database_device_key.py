"""Source-level checks for the two macOS distributions and the Share target."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[3]
APP = ROOT / "Telegram-Mac/app/AppDelegate.swift"
SHARE = ROOT / "TelegramShare/ShareViewController.swift"
SETUP = ROOT / "Telegram-Mac/account/AccountManagerSetup.swift"
EXPORT = ROOT / "packages/TelegramUtils/Sources/TelegramUtils/ManageSharedAccountInfo.swift"


class DatabaseDeviceKeyTests(unittest.TestCase):
    def test_passcode_fixture_uses_current_launch_and_completion(self):
        import runpy
        folder = ROOT / 'tools' / 'tests' / 'passcode-integration'
        fixture = runpy.run_path(str(folder / 'compatibility.py'))['launch_metadata_fixture'](APP.read_text())
        self.assertIn('combineLatest(passcodeSignal, initialThemeSignal, localizationSignal)', fixture)
        self.assertIn('migrateLegacyAccountPasscode(passcode', fixture)
        self.assertIn('if $0.getAccessChallengeData() == passcode', fixture)
        self.assertNotIn('self.finishLaunchApp(', fixture)

    def test_no_plaintext_account_export(self):
        for path in (APP, SHARE, EXPORT):
            source = path.read_text()
            self.assertFalse("storeAccountsData(" in source or "sharedAccountInfos(" in source, path)
        self.assertIn('accounts-shared-data', EXPORT.read_text())
        self.assertNotIn('JSONEncoder', EXPORT.read_text())

    def test_owner_creates_and_share_only_reads(self):
        source = SETUP.read_text()
        provider = source.split('func configureDatabaseDeviceKey() {', 1)[1].split('\n}', 1)[0]
        for guard in ('#if SHARE', 'let owner = false', 'let owner = true', 'owner: owner'):
            self.assertIn(guard, provider)
        self.assertIn('kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly', source)

    def test_session_protection_reaches_both_processes(self):
        for path in (APP, SHARE):
            source = path.read_text()
            self.assertTrue('protectedMetadataParameters(' in source, path)
            self.assertTrue('protectedDatabaseParameters(' in source, path)
            self.assertTrue('MediaBox.encryptsNewMediaByDefault = true' in source, path)
        self.assertTrue('>.openProtected(' in APP.read_text())
        self.assertTrue('>.openReadOnly(' in SHARE.read_text())
        self.assertTrue('migrateAccountFiles(' in SETUP.read_text())

    def test_device_key_failure_is_not_a_downgrade(self):
        implementation = (ROOT / "submodules/BuildConfig/Sources/AppEncryptionParameters.m").read_text()
        self.assertIn("if (databaseDeviceKeyOwner || deviceBound || payload.length != 48)", implementation)
        self.assertTrue("guard databaseEnvelopeVerifiesDeviceKey(rootPath: rootPath, status: .ok)" in APP.read_text())
        common = SETUP.read_text().split("func sharedDatabaseDeviceKey(", 1)[1].split("func configureDatabaseDeviceKey()", 1)[0]
        self.assertIn("sharedDeviceService(group)", common)
        self.assertIn("guard create else", common)
        self.assertIn("session-enrolled", common)

    def test_lookup_scope_ends_before_a_later_retry(self):
        source = SETUP.read_text()
        self.assertTrue("final class DatabaseKeyLookupAttempt" in source)
        for path in (APP, SHARE):
            self.assertIn("defer { keyAttempt.finish() }", path.read_text())
        self.assertIn("errSecUserCanceled", source)
        self.assertIn("errSecAuthFailed", source)

    def test_missing_key_has_manual_retry_and_explicit_recovery(self):
        root = ROOT / "packages/PasscodeUI/Sources/PasscodeUI"
        state = (root / "ColdStartLockState.swift").read_text()
        retry = state.split("var offersRetry: Bool {", 1)[1].split("var offersQuit:", 1)[0]
        self.assertTrue(".unrecoverable(.deviceKeyMissing)" in retry)
        lock = (root / "ColdStartLock.swift").read_text()
        self.assertIn("self.recheckBeforeErase", lock)
        self.assertIn("data.isDestructive = true", lock)
        self.assertIn("if state.offersReset", lock)
        self.assertIn("guard status == .deviceKeyUnavailable", (root / "DeviceKeyRecovery.swift").read_text())

    def test_reset_stops_before_marking_without_exclusive_lock(self):
        body = APP.read_text().split("let lock = acquireLocalWipeLock(rootPath: rootPath)", 1)[1]
        guard = body.split("guard writeLocalWipeMarker", 1)[0]
        self.assertIn("guard lock >= 0", guard)
        self.assertIn("subscriber.putNext(false)", guard)
        self.assertIn("return EmptyDisposable", guard)

    def test_metadata_does_not_open_plaintext_in_production(self):
        for path in (APP, SHARE):
            source = path.read_text()
            self.assertFalse('case .plaintext:' in source and 'Encryption = nil' in source, path)
            self.assertFalse('encryptionParameters = nil' in source, path)


if __name__ == "__main__":
    unittest.main()
