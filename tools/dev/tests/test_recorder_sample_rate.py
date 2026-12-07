"""The voice recorder never writes a device's nominal sample rate and converts through AudioRecorderPacketPipeline."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from nanogram import config  # noqa: E402

SOURCE = config.ROOT / "packages/MediaRecorderUI/Sources/MediaRecorderUI/ManagedAudioRecorder.swift"


class RecorderSampleRateTests(unittest.TestCase):
    def setUp(self):
        self.source = SOURCE.read_text(encoding="utf-8")

    def test_the_device_nominal_rate_is_read_never_written(self):
        self.assertNotIn("AudioObjectSetPropertyData", self.source)
        self.assertIn("kAudioDevicePropertyNominalSampleRate", self.source)

    def test_capture_goes_through_the_packet_pipeline(self):
        self.assertIn("AudioRecorderPacketPipeline", self.source)

    def test_the_configuration_listeners_are_installed(self):
        for name in ["kAudioDevicePropertyDeviceIsAlive", "kAudioDevicePropertyNominalSampleRate", "kAudioHardwarePropertyDefaultInputDevice"]:
            self.assertIn(name, self.source)

    def test_the_default_device_listener_only_follows_the_system_default(self):
        self.assertIn("followsSystemDefault", self.source)


if __name__ == "__main__":
    unittest.main()
