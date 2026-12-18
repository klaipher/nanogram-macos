import XCTest
import AVFoundation
import LoomNative

final class DisplaySinkTests: XCTestCase {
    func testQueueAndFlushUseTheSameRenderer() async {
        await MainActor.run {
            let layer = AVSampleBufferDisplayLayer()
            if #available(macOS 14.0, *) {
                XCTAssertTrue(layer.videoSink as AnyObject === layer.sampleBufferRenderer)
            } else {
                XCTAssertTrue(layer.videoSink as AnyObject === layer)
            }
            layer.videoSink.flush()
            layer.discardDisplayedFrame()
        }
    }
}
