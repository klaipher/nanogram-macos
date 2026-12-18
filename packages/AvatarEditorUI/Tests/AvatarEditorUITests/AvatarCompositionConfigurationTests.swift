import AVFoundation
import XCTest
@testable import AvatarEditorUI

final class AvatarCompositionConfigurationTests: XCTestCase {
    func testRotatedCropMapsToSquareAndKeepsTrackAndTiming() throws {
        let transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let geometry = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: CGSize(width: 1920, height: 1080), transform: transform))
        XCTAssertEqual(geometry.size, CGSize(width: 1080, height: 1920))
        let asset = AVMutableComposition()
        let track = try XCTUnwrap(asset.addMutableTrack(withMediaType: .video, preferredTrackID: 7))
        let duration = CMTime(value: 1234, timescale: 600)
        let selection = CGRect(x: 10, y: 20, width: 161, height: 161)
        let video = try XCTUnwrap(editedAvatarVideoComposition(track: track, geometry: geometry, duration: duration, selection: selection, viewSize: CGSize(width: 540, height: 960)))
        XCTAssertEqual(video.renderSize, CGSize(width: 320, height: 320))
        XCTAssertEqual(video.frameDuration, CMTime(value: 1, timescale: 30))
        let instruction = try XCTUnwrap(video.instructions.first as? AVVideoCompositionInstruction)
        XCTAssertEqual(instruction.timeRange, CMTimeRange(start: .zero, duration: duration))
        let layer = try XCTUnwrap(instruction.layerInstructions.first)
        XCTAssertEqual(layer.trackID, track.trackID)
        var matrix = CGAffineTransform.identity
        XCTAssertTrue(layer.getTransformRamp(for: .zero, start: &matrix, end: nil, timeRange: nil))
        let result = CGPoint(x: 40, y: 1060).applying(matrix)
        XCTAssertEqual(result.x, 0, accuracy: 0.00001)
        XCTAssertEqual(result.y, 0, accuracy: 0.00001)
        XCTAssertNil(editedAvatarVideoComposition(track: track, geometry: geometry, duration: .invalid))
        XCTAssertNil(editedAvatarVideoComposition(track: track, geometry: geometry, duration: duration, selection: .zero, viewSize: geometry.size))
    }

    func testMirroredBoundsAndInvalidGeometry() throws {
        let mirrored = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: CGSize(width: 640, height: 480), transform: CGAffineTransform(scaleX: -1, y: 1)))
        XCTAssertEqual(CGPoint.zero.applying(mirrored.transform), CGPoint(x: 640, y: 0))
        XCTAssertNil(EditedAvatarVideoGeometry(naturalSize: .zero, transform: .identity))
        XCTAssertNil(EditedAvatarVideoGeometry(naturalSize: mirrored.size, transform: CGAffineTransform(scaleX: 0, y: 1)))
    }
}
