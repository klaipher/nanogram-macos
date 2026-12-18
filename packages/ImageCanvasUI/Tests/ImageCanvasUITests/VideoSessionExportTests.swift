import AVFoundation
import XCTest
import VideoTrimming

final class VideoSessionExportTests: XCTestCase {
    func testFailureCompletesOnceAndNeverReportsSuccess() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = AVURLAsset(url: folder.appendingPathComponent("missing.mp4"))
        let session = try XCTUnwrap(AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough))
        let completed = expectation(description: "failed export")
        completed.assertForOverFulfill = true
        let output = folder.appendingPathComponent("output.mp4")
        let cancel = exportVideoSession(session, to: output, as: .mp4) { success in
            XCTAssertFalse(success)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
        cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testImmediateCancellationFinishesOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = AVURLAsset(url: folder.appendingPathComponent("missing.mp4"))
        let session = try XCTUnwrap(AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough))
        let completed = expectation(description: "cancelled export")
        completed.assertForOverFulfill = true
        let cancel = exportVideoSession(session, to: folder.appendingPathComponent("output.mp4"), as: .mp4) { success in
            XCTAssertFalse(success)
            completed.fulfill()
        }
        cancel()
        cancel()
        wait(for: [completed], timeout: 5)
    }
}
