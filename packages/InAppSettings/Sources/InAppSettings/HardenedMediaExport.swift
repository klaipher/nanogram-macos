// Clients of InAppSettings need only the media policy. HardenedMedia also declares `LockdownMode` (the system Lockdown Mode
// probe), which would make Telegram's in-app `LockdownMode` (packages/LockdownMode, since macOS 13.3.0) ambiguous in every
// file that imports both InAppSettings and LockdownMode, so only HardenedMediaPolicy is re-exported.
@_exported import struct HardenedMedia.HardenedMediaPolicy
