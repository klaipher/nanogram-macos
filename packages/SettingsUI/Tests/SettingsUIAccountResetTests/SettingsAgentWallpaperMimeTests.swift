import Foundation
import Postbox
import XCTest
@testable import SettingsUI

final class SettingsAgentWallpaperMimeTests: XCTestCase {
    func testPlainAndEncryptedWallpaperSignatures() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let mediaBox = MediaBox(basePath: root.path, isMainProcess: false)
        defer { withExtendedLifetime(mediaBox) {} }
        let key = try XCTUnwrap(MediaBoxEncryptionKey(id: 1, key: Data(repeating: 42, count: 32)))
        mediaBox.encryptionKeyProvider = { key }
        for encrypted in [false, true] {
            mediaBox.encryptWrites = encrypted
            for (data, expected) in [
                (Data([0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]), "image/png"),
                (Data([0xff, 0xd8, 0xff, 0xe0, 0, 16]), "image/jpeg"),
                (Data([0x89, 0x50]), "image/jpeg")
            ] {
                let path = root.appendingPathComponent(UUID().uuidString).path
                XCTAssertTrue(MediaBoxContent.write(data, to: path))
                XCTAssertEqual(MediaBoxContent.isEncrypted(path: path), encrypted)
                XCTAssertEqual(SettingsAgentAppearance.wallpaperMimeType(path: path), expected)
            }
        }
        XCTAssertEqual(SettingsAgentAppearance.wallpaperMimeType(path: nil), "image/jpeg")
        XCTAssertEqual(SettingsAgentAppearance.wallpaperMimeType(path: root.appendingPathComponent("missing").path), "image/jpeg")
    }
}
