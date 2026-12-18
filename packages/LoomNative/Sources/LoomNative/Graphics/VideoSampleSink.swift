import AVFoundation

public extension AVSampleBufferDisplayLayer {
    var videoSink: any AVQueuedSampleBufferRendering {
        if #available(macOS 14.0, *) {
            return self.sampleBufferRenderer
        }
        return self
    }

    func discardDisplayedFrame() {
        if #available(macOS 14.0, *) {
            self.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        } else {
            self.flushAndRemoveImage()
        }
    }
}
