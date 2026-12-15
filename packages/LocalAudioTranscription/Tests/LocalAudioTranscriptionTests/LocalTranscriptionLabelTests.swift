import XCTest
@testable import LocalAudioTranscription

final class LocalTranscriptionLabelTests: XCTestCase {
    func testServerFallbackTranscribesLocallyOnlyForVoiceWithoutServerText() {
        XCTAssertFalse(LocalAudioTranscription.shouldTranscribeLocally(isEnabled: false, isVoice: true, hasServerTranscription: false))
        XCTAssertTrue(LocalAudioTranscription.shouldTranscribeLocally(isEnabled: true, isVoice: true, hasServerTranscription: false))
        XCTAssertFalse(LocalAudioTranscription.shouldTranscribeLocally(isEnabled: true, isVoice: false, hasServerTranscription: false))
        XCTAssertFalse(LocalAudioTranscription.shouldTranscribeLocally(isEnabled: true, isVoice: true, hasServerTranscription: true))
    }

    func testOnlyFinishedLocalResultsAreMarkedOnDevice() {
        XCTAssertTrue(LocalAudioTranscription.isOnDevice(transcriptionId: 0, isPending: false))
        XCTAssertFalse(LocalAudioTranscription.isOnDevice(transcriptionId: 0, isPending: true))
        XCTAssertFalse(LocalAudioTranscription.isOnDevice(transcriptionId: 5_123_456_789, isPending: false))
    }
}
