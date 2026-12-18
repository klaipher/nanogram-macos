import AVFoundation
import XCTest
@testable import StoriesUI

final class StoryVideoConfigurationTests: XCTestCase {
    func testCompositionRetainsCustomCompositorAndTimeline() throws {
        let size = CGSize(width: 720, height: 1280)
        let duration = CMTime(value: 91, timescale: 30)
        let range = CMTimeRange(start: .zero, duration: duration)
        let instruction: AVVideoCompositionInstruction
        if #available(macOS 26.0, *) {
            instruction = AVVideoCompositionInstruction(configuration: .init(timeRange: range))
        } else {
            let mutable = AVMutableVideoCompositionInstruction()
            mutable.timeRange = range
            instruction = mutable
        }
        let classes: [AVVideoCompositing.Type] = [StoryVideoNoteCompositor.self, StoryCollageVideoCompositor.self]
        for compositor in classes {
            let video = StoryVideoComposition.makeVideo(size: size, compositor: compositor, instructions: [instruction])
            XCTAssertEqual(video.renderSize, size)
            XCTAssertEqual(video.frameDuration, CMTime(value: 1, timescale: 30))
            XCTAssertEqual(video.instructions.count, 1)
            XCTAssertEqual(video.instructions.first?.timeRange, range)
            XCTAssertTrue(video.customVideoCompositorClass === compositor)
            XCTAssertNil(video.colorPrimaries)
            XCTAssertNil(video.colorTransferFunction)
            XCTAssertNil(video.colorYCbCrMatrix)
        }
    }
}
