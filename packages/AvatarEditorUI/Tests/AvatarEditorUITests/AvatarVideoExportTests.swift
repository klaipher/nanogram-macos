import AVFoundation
import XCTest
@testable import AvatarEditorUI

final class AvatarVideoExportTests: XCTestCase {
    func testTrimmedThumbnailAndKeyFrameUseDifferentOrigins() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 10, leftTrim: 0.25, rightTrim: 0.75, keyFrame: 0.9))
        XCTAssertEqual(range.timeRange.start.seconds, 2.5, accuracy: 0.001)
        XCTAssertEqual(range.timeRange.duration.seconds, 5, accuracy: 0.001)
        XCTAssertEqual(range.thumbnailTime.seconds, 7.45, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(range.keyFrame), 4.95, accuracy: 0.001)
    }

    func testProgressIsFiniteAndBounded() {
        XCTAssertNil(AvatarExportMedia.progress(.nan))
        XCTAssertNil(AvatarExportMedia.progress(.infinity))
        XCTAssertEqual(AvatarExportMedia.progress(-0.2), 0)
        XCTAssertEqual(AvatarExportMedia.progress(0.75), 0.75)
        XCTAssertEqual(AvatarExportMedia.progress(2.0), 1)
    }

    func testMissingThumbnailDoesNotBecomeSuccess() {
        let completed = expectation(description: "thumbnail")
        completed.assertForOverFulfill = true
        let generator = AVAssetImageGenerator(asset: AVMutableComposition())
        let cancel = AvatarExportMedia.thumbnail(generator, at: .zero) { image in
            XCTAssertNil(image)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
        cancel()
    }

    func testCancellationNeverConfirmsMissingOutput() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = AVURLAsset(url: folder.appendingPathComponent("input.mov"))
        let session = try XCTUnwrap(AVAssetExportSession(asset: source, presetName: AVAssetExportPresetMediumQuality))
        let completed = expectation(description: "cancelled")
        completed.assertForOverFulfill = true
        let url = folder.appendingPathComponent("out.mp4")
        let cancel = AvatarExportMedia.write(session, to: url) { duration in
            XCTAssertNil(duration)
            completed.fulfill()
        }
        cancel()
        cancel()
        wait(for: [completed], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
