import AVFoundation
import XCTest
@testable import TelegramUtils

final class CaptureDeviceTypesTests: XCTestCase {
    @available(macOS 14.0, *)
    func testVideoAndMuxedCaptureTypes() {
        let video = captureDeviceTypes(for: .video)
        XCTAssertEqual(video, [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera])
        XCTAssertEqual(captureDeviceTypes(for: .muxed), [.external])
    }

    @available(macOS 14.0, *)
    func testAudioAndUnsupportedDeviceTypes() {
        XCTAssertEqual(captureDeviceTypes(for: .audio), [.microphone, .external])
        XCTAssertTrue(captureDeviceTypes(for: .text).isEmpty)
    }
}
