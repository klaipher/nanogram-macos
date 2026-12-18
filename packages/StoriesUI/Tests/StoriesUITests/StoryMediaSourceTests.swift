import AVFoundation
import XCTest
@testable import StoriesUI

final class StoryMediaSourceTests: XCTestCase {
    func testTrimRespectsNonzeroTrackStartAndEnd() throws {
        let base = CMTimeRange(start: CMTime(value: 31, timescale: 24), duration: CMTime(value: 91, timescale: 24))
        let clip = StoryCollageTile.trackRange(base, trim: 0.5...5)
        XCTAssertEqual(clip.start, base.start + CMTime(value: 300, timescale: 600))
        XCTAssertEqual(clip.end, base.end)
    }

    func testAudioClipPreservesOffsetAndIgnoresMissingOverlap() throws {
        let source = CMTimeRange(start: CMTime(value: 5, timescale: 2), end: CMTime(value: 12, timescale: 2))
        let clip = CMTimeRange(start: CMTime(value: 4, timescale: 2), end: CMTime(value: 8, timescale: 2))
        let offset = CMTime(value: 3, timescale: 2)
        let audio = try XCTUnwrap(StoryCreationVideoNote.audioClip(source: source, range: clip, at: offset))
        XCTAssertEqual(audio.range, CMTimeRange(start: source.start, end: clip.end))
        XCTAssertEqual(audio.position, CMTime(value: 4, timescale: 2))
        XCTAssertNil(StoryCreationVideoNote.audioClip(source: source, range: CMTimeRange(start: source.end, duration: offset), at: .zero))
    }
}
