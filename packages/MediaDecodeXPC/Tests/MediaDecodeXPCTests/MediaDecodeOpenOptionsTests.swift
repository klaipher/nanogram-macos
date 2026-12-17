import XCTest
import Foundation
import MediaDecodeFFmpeg
@testable import MediaDecodeXPC

final class MediaDecodeOpenOptionsTests: XCTestCase {
    func testStandardOptionsSendNothing() {
        XCTAssertTrue(MediaDecodeOpenOptions.standard.wire.isEmpty)
        XCTAssertEqual(MediaDecodeOpenOptions(wire: Data()), .standard)
        XCTAssertEqual(MediaDecodeOpenOptions(opusComplexity: 0, opusBandwidthExtension: true), .standard)
        XCTAssertEqual(MediaDecodeOpenOptions(opusComplexity: -3), .standard)
    }

    func testOpusEnhancementRoundTrips() {
        let nolace = MediaDecodeOpenOptions(opusComplexity: 7, opusBandwidthExtension: true)
        XCTAssertEqual(nolace.wire, MediaDecodeWire.encode([1, 7, 1]))
        XCTAssertEqual(MediaDecodeOpenOptions(wire: nolace.wire), nolace)
        let lace = MediaDecodeOpenOptions(opusComplexity: 6)
        XCTAssertFalse(lace.opusBandwidthExtension)
        XCTAssertEqual(MediaDecodeOpenOptions(wire: lace.wire), lace)
        XCTAssertEqual(MediaDecodeOpenOptions(opusComplexity: 12).opusComplexity, MediaDecodeOpenOptions.maximumOpusComplexity)
    }

    func testScrubPreviewRoundTripsAndOldWireMeansPlayback() {
        let scrub = MediaDecodeOpenOptions(scrubPreview: true)
        XCTAssertNotEqual(scrub, .standard)
        XCTAssertEqual(scrub.wire, MediaDecodeWire.encode([1, 0, 0, 1]))
        XCTAssertEqual(MediaDecodeOpenOptions(wire: scrub.wire), scrub)
        let both = MediaDecodeOpenOptions(opusComplexity: 7, opusBandwidthExtension: true, scrubPreview: true)
        XCTAssertEqual(MediaDecodeOpenOptions(wire: both.wire), both)
        XCTAssertEqual(MediaDecodeOpenOptions(wire: MediaDecodeWire.encode([1, 7, 1])), MediaDecodeOpenOptions(opusComplexity: 7, opusBandwidthExtension: true))
        XCTAssertFalse(MediaDecodeOpenOptions(wire: MediaDecodeWire.encode([1, 7, 1]))?.scrubPreview ?? true)
    }

    func testLaterVersionsKeepTheFieldsThisVersionKnows() {
        XCTAssertEqual(MediaDecodeOpenOptions(wire: MediaDecodeWire.encode([2, 7, 1, 42])), MediaDecodeOpenOptions(opusComplexity: 7, opusBandwidthExtension: true))
    }

    func testMalformedOptionsAreRejected() {
        let malformed: [Data] = [
            Data([1]),
            MediaDecodeWire.encode([1]),
            MediaDecodeWire.encode([1, 7]),
            MediaDecodeWire.encode([0, 7, 1]),
            MediaDecodeWire.encode([1, 11, 0]),
            MediaDecodeWire.encode([1, -1, 0]),
            MediaDecodeWire.encode([1, 7, 2]),
            MediaDecodeWire.encode(Array(repeating: 1, count: 17))
        ]
        for wire in malformed {
            XCTAssertNil(MediaDecodeOpenOptions(wire: wire))
        }
    }

    func testDecoderWithoutOptionsIsTheStockDecoder() throws {
        let path = try voiceFixture()
        let stock = try decode(path, playback: nil)
        let standard = try decode(path, playback: MDPlaybackOptions(opusComplexity: 0, opusBandwidthExtension: false, scrubPreview: false, softwareThreads: 0, softwareThreadsMinimumPixels: 0))
        XCTAssertGreaterThan(stock.count, 100_000)
        XCTAssertEqual(stock, standard)
    }

    func testPlaybackOptionsEnhanceOpusVoiceAndKeepTheLength() throws {
        let path = try voiceFixture()
        let stock = try decode(path, playback: nil)
        let enhanced = try decode(path, playback: MDPlaybackOptions(opusComplexity: 7, opusBandwidthExtension: true, scrubPreview: false, softwareThreads: 0, softwareThreadsMinimumPixels: 0))
        XCTAssertGreaterThan(stock.count, 100_000)
        XCTAssertEqual(stock.count, enhanced.count)
        XCTAssertNotEqual(stock, enhanced)
    }

    func testPlaybackOptionsDoNotTouchVideo() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let path = root.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4").path
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("fixture h264 is unavailable") }
        let descriptor = Darwin.open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw XCTSkip("cannot open \(path)") }
        defer { Darwin.close(descriptor) }
        let decoder = MDDecoderOpenPlaybackWithBudget(descriptor, true, false, false, MDPlaybackOptions(opusComplexity: 7, opusBandwidthExtension: true, scrubPreview: false, softwareThreads: 0, softwareThreadsMinimumPixels: 0), Unmanaged.passUnretained(self).toOpaque(), { _, _ in true })
        XCTAssertNotNil(decoder)
        MDDecoderClose(decoder)
    }

    private func voiceFixture() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("submodules/telegram-ios/submodules/MediaPlayer/Tests/Resources/voice_silk_wb.opus")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("fixture voice_silk_wb is unavailable") }
        return url.path
    }

    private func decode(_ path: String, playback: MDPlaybackOptions?) throws -> Data {
        let descriptor = Darwin.open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw XCTSkip("cannot open \(path)") }
        defer { Darwin.close(descriptor) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let reserve: MDWorkingReserve = { _, _ in true }
        let opened: OpaquePointer?
        if let playback {
            opened = MDDecoderOpenPlaybackWithBudget(descriptor, false, false, false, playback, context, reserve)
        } else {
            opened = MDDecoderOpenWithBudget(descriptor, false, false, false, context, reserve)
        }
        let decoder = try XCTUnwrap(opened)
        defer { MDDecoderClose(decoder) }
        XCTAssertEqual(MDDecoderGetInfo(decoder).sampleRate, 44100)
        var pcm = Data()
        var status: Int32 = 1
        while status == 1 {
            var frame = MDDecodedFrame()
            status = MDDecoderRead(decoder, &frame)
            if status == 1, let bytes = frame.audioBytes { pcm.append(bytes, count: Int(frame.audioByteCount)) }
            MDDecodedFrameRelease(&frame)
        }
        XCTAssertEqual(status, 0)
        return pcm
    }
}
