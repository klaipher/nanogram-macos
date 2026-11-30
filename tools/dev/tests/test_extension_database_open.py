"""The Share extension opens the account manager with the failable read-only open (iOS spec I-26; upstream 13.3's
openReadOnly) and shows the failure screen instead of crashing when the databases cannot be opened."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SHARE = config.ROOT / "TelegramShare" / "ShareViewController.swift"


class ShareExtensionDatabaseOpenTests(unittest.TestCase):
    def setUp(self):
        self.text = SHARE.read_text(encoding="utf-8")

    def test_the_share_extension_uses_the_failable_open(self):
        self.assertIn("AccountManager<TelegramAccountManagerTypes>.openReadOnly(", self.text)

    def test_it_never_uses_the_app_open_that_traps_and_removes_databases(self):
        self.assertIsNone(re.search(r"=\s*AccountManager<TelegramAccountManagerTypes>\(", self.text))
        self.assertNotIn("removeDatabaseOnError: true", self.text)

    def test_a_failed_open_refuses_with_the_failure_screen_and_returns(self):
        match = re.search(r"openReadOnly\(.*?else \{(.*?)\n        \}", self.text, re.S)
        self.assertIsNotNone(match)
        self.assertIn("refuseAccountsMetadata(.databaseUnavailable", match.group(1))
        self.assertIn("return", match.group(1))
        self.assertIn("SEPasslockController(status:", self.text)

    def test_the_failure_screen_has_no_comments_or_force_unwraps(self):
        start = self.text.index("private func presentAccountsMetadataFailure")
        end = self.text.index("private func openAccountsMetadataAndLaunch")
        body = self.text[start:end]
        self.assertNotIn("//", body)
        self.assertIsNone(re.search(r"\w!(?![=])", body))


if __name__ == "__main__":
    unittest.main()
