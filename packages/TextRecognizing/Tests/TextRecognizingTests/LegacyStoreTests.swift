import XCTest
@testable import TextRecognizing

final class LegacyStoreTests: XCTestCase {
    func testOldRecognitionFilesAreRemovedOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LegacyStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("postbox/media", isDirectory: true)
        let legacy = root.appendingPathComponent("postbox/text-recognition", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("0_1.json"))
        try Data("keep".utf8).write(to: media.appendingPathComponent("photo"))

        XCTAssertTrue(LiveTextLegacyStore.removeFiles(mediaBoxBasePath: media.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.appendingPathComponent("photo").path))
        XCTAssertFalse(LiveTextLegacyStore.removeFiles(mediaBoxBasePath: media.path))
        XCTAssertEqual(LiveTextLegacyStore.preferencesKey, 1003)
    }
}
