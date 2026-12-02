"""Owner decision for the 13.3/13.5 round: the database key is never bound to a keychain item on the Mac.

Upstream 13.3 seals the database key with a per-device key from the keychain. Our direct and App Store editions share
one data folder but not one keychain item: the direct edition has no application-identifier, so its item lives in the
file keychain with an access list that trusts only its own bundle, and the App Store edition cannot read it without a
prompt (reads run with interaction off). A device-bound envelope written by one edition would leave the database
unreadable in the other. The Mac therefore keeps the passcode envelopes of 13.2: no device key is ever created and no
envelope is upgraded, while an existing device-bound envelope (only test builds of the parked 13.3 merge wrote one)
still opens with the key it was sealed with."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SETUP = config.ROOT / "Telegram-Mac" / "account" / "AccountManagerSetup.swift"


class DatabaseDeviceKeyTests(unittest.TestCase):
    def setUp(self):
        text = SETUP.read_text(encoding="utf-8")
        start = text.index("func configureDatabaseDeviceKey() {")
        self.body = text[start:text.index("\n}\n", start)]

    def test_the_provider_only_reads_existing_keys(self):
        self.assertRegex(self.body, r"readDatabaseDeviceKey\(rootPath: rootPath, create: false\)")
        self.assertNotIn("create: create", self.body)

    def test_no_process_owns_device_key_creation_or_envelope_upgrades(self):
        self.assertRegex(self.body, r"\}, owner: false\)")
        self.assertIsNone(re.search(r"owner: (true|owner)", self.body))


if __name__ == "__main__":
    unittest.main()
