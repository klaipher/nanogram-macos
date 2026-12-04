import XCTest
import Postbox
import SwiftSignalKit
@testable import ChatUI

final class ChatLeasedVoiceTranscriptionTests: XCTestCase {
    private var directory: URL?
    private var mediaBox: MediaBox?

    override func tearDown() {
        mediaBox = nil
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        super.tearDown()
    }

    private func makeEncryptedFile(_ plaintext: Data) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("leased-voice-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        let mediaBox = MediaBox(basePath: directory.path, isMainProcess: false)
        let key = try XCTUnwrap(MediaBoxEncryptionKey(id: 1, key: Data((0 ..< 32).map { UInt8($0) &* 7 &+ 3 })))
        mediaBox.encryptionKeyProvider = { key }
        mediaBox.encryptWrites = true
        self.mediaBox = mediaBox
        let path = directory.appendingPathComponent("voice-resource").path
        XCTAssertTrue(MediaBoxContent.write(plaintext, to: path))
        XCTAssertTrue(MediaBoxContent.isEncrypted(path: path))
        XCTAssertNotEqual(FileManager.default.contents(atPath: path), plaintext)
        return path
    }

    func testTranscriberReadsThePlaintextOfAnEncryptedVoiceFile() throws {
        let plaintext = Data("OggS voice payload".utf8)
        let path = try makeEncryptedFile(plaintext)
        let data = MediaResourceData(path: path, offset: 0, size: Int64(plaintext.count), complete: true)
        var leasedPath: String?
        var leasedContents: Data?
        var results: [String?] = []

        let disposable = transcribeLeasedVoice(data, transcribe: { path in
            leasedPath = path
            leasedContents = FileManager.default.contents(atPath: path)
            return .single("hello")
        }).start(next: { results.append($0) })

        XCTAssertNotNil(leasedPath)
        XCTAssertNotEqual(leasedPath, path)
        XCTAssertEqual(leasedContents, plaintext)
        XCTAssertEqual(results, ["hello"])
        disposable.dispose()
    }

    func testMissingFileReportsFailureWithoutTranscribing() {
        let data = MediaResourceData(path: "/nonexistent/" + UUID().uuidString, offset: 0, size: 1, complete: true)
        var called = false
        var results: [String?] = []

        let disposable = transcribeLeasedVoice(data, transcribe: { _ in
            called = true
            return .single("unexpected")
        }).start(next: { results.append($0) })

        XCTAssertFalse(called)
        XCTAssertEqual(results, [nil])
        disposable.dispose()
    }
}
