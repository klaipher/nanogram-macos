import XCTest
import CoreMedia
import CoreVideo
import TelegramMediaPlayer
@testable import SoftwareVideoPlayer

private func makeFrame(pts: CMTime, duration: CMTime) -> MediaTrackFrame {
    var pixelBuffer: CVPixelBuffer?
    XCTAssertEqual(CVPixelBufferCreate(nil, 4, 4, kCVPixelFormatType_32BGRA, nil, &pixelBuffer), kCVReturnSuccess)
    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer!, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer!, formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sample)
    return MediaTrackFrame(type: .video, sampleBuffer: sample!, resetDecoder: false, decoded: true)
}

private final class FakeSink: GifSampleSink {
    var ready = true
    var recovery = false
    var enqueued: [CMTime] = []
    var enqueueThreads: [Bool] = []
    var flushes = 0
    var readyAfterEnqueue = true

    var isReadyForMoreMediaData: Bool { ready }
    var needsRecovery: Bool { recovery }

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        enqueued.append(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        enqueueThreads.append(Thread.isMainThread)
        ready = readyAfterEnqueue
    }

    func flush() {
        flushes += 1
        recovery = false
        enqueued.removeAll()
    }
}

final class GifLoopTimelineTests: XCTestCase {
    private let rates: [Int32] = [12, 20, 24, 25, 30, 60]

    func testContentSpeedIsExactForCommonFrameRates() {
        for fps in rates {
            var timeline = GifLoopTimeline()
            let duration = CMTime(value: 1, timescale: fps)
            for loop in 0 ..< 3 {
                for index in 0 ..< Int64(fps) * 2 {
                    let placed = timeline.note(pts: CMTime(value: index, timescale: fps), duration: duration)
                    let expected = CMTime(value: Int64(loop) * Int64(fps) * 2 + index, timescale: fps)
                    XCTAssertEqual(CMTimeCompare(placed, expected), 0, "fps \(fps) loop \(loop) frame \(index)")
                }
                XCTAssertTrue(timeline.completeLoop())
            }
        }
    }

    func testDisplayedFramesPerSecondMatchSourceRateWithoutResampling() {
        for fps in rates {
            var timeline = GifLoopTimeline()
            let duration = CMTime(value: 1, timescale: fps)
            var placedTimes: [CMTime] = []
            for _ in 0 ..< 4 {
                for index in 0 ..< Int64(fps) {
                    placedTimes.append(timeline.note(pts: CMTime(value: index, timescale: fps), duration: duration))
                }
                XCTAssertTrue(timeline.completeLoop())
            }
            var shown = Set<Int>()
            let displayRate = 60
            for tick in 0 ..< displayRate * 3 {
                let now = CMTime(value: Int64(tick), timescale: Int32(displayRate))
                if let index = placedTimes.lastIndex(where: { CMTimeCompare($0, now) <= 0 }) {
                    shown.insert(index)
                }
            }
            XCTAssertEqual(shown.count, Int(fps) * 3, "fps \(fps)")
        }
    }

    func testLoopBoundaryHasNoGapAndNoOverlap() {
        var timeline = GifLoopTimeline()
        let duration = CMTime(value: 1, timescale: 25)
        var last = CMTime.invalid
        for loop in 0 ..< 5 {
            for index in 0 ..< 10 {
                let placed = timeline.note(pts: CMTime(value: Int64(index), timescale: 25), duration: duration)
                if last.isValid {
                    XCTAssertEqual(CMTimeCompare(CMTimeSubtract(placed, last), duration), 0, "loop \(loop) frame \(index)")
                }
                last = placed
            }
            XCTAssertTrue(timeline.completeLoop())
        }
        XCTAssertEqual(timeline.loopsCompleted, 5)
    }

    func testMissingDurationFallsBackToTheConfiguredFrameDuration() {
        var timeline = GifLoopTimeline(fallbackDuration: CMTime(value: 1, timescale: 10))
        timeline.note(pts: .zero, duration: .invalid)
        timeline.note(pts: CMTime(value: 1, timescale: 10), duration: .zero)
        XCTAssertTrue(timeline.completeLoop())
        XCTAssertEqual(CMTimeCompare(timeline.offset, CMTime(value: 2, timescale: 10)), 0)
    }

    func testEmptyLoopIsRejected() {
        var timeline = GifLoopTimeline()
        XCTAssertFalse(timeline.completeLoop())
        XCTAssertEqual(CMTimeCompare(timeline.offset, .zero), 0)
    }

    func testResetStartsTheTimelineOver() {
        var timeline = GifLoopTimeline()
        timeline.note(pts: .zero, duration: CMTime(value: 1, timescale: 30))
        XCTAssertTrue(timeline.completeLoop())
        timeline.reset()
        XCTAssertEqual(CMTimeCompare(timeline.offset, .zero), 0)
        XCTAssertEqual(timeline.loopsCompleted, 0)
        XCTAssertEqual(CMTimeCompare(timeline.note(pts: .zero, duration: CMTime(value: 1, timescale: 30)), .zero), 0)
    }
}

final class GifPlaybackClockTests: XCTestCase {
    func testPausedClockDoesNotAdvanceAndResumeContinuesFromThePausedTime() throws {
        let clock = try XCTUnwrap(GifPlaybackClock())
        XCTAssertFalse(clock.isPlaying)
        clock.setPlaying(true)
        Thread.sleep(forTimeInterval: 0.05)
        clock.setPlaying(false)
        let paused = clock.time
        XCTAssertGreaterThan(paused.seconds, 0.03)
        Thread.sleep(forTimeInterval: 0.08)
        XCTAssertEqual(clock.time.seconds, paused.seconds, accuracy: 0.0001)
        clock.setPlaying(true)
        XCTAssertTrue(clock.isPlaying)
        Thread.sleep(forTimeInterval: 0.03)
        XCTAssertGreaterThan(clock.time.seconds, paused.seconds + 0.02)
        XCTAssertLessThan(clock.time.seconds, paused.seconds + 0.5)
    }

    func testAnchorMovesTheClockWithoutChangingTheRate() throws {
        let clock = try XCTUnwrap(GifPlaybackClock())
        clock.setPlaying(true)
        clock.anchor(at: CMTime(value: 7, timescale: 1))
        XCTAssertTrue(clock.isPlaying)
        XCTAssertGreaterThanOrEqual(clock.time.seconds, 7)
        XCTAssertLessThan(clock.time.seconds, 8)
    }
}

final class GifSampleFeederTests: XCTestCase {
    private let duration = CMTime(value: 1, timescale: 30)

    private func frame(_ index: Int64) -> MediaTrackFrame {
        makeFrame(pts: CMTime(value: index, timescale: 30), duration: duration)
    }

    func testFramesAreEnqueuedInPresentationOrderWithTheirOwnTimestamps() {
        let sink = FakeSink()
        let feeder = GifSampleFeeder(sink: sink, anchor: { _ in }, didEnqueueFirst: {})
        feeder.add(frame(2))
        feeder.add(frame(0))
        feeder.add(frame(1))
        feeder.drain()
        XCTAssertEqual(sink.enqueued.map { $0.value }, [0, 1, 2])
        XCTAssertTrue(feeder.pending.isEmpty)
    }

    func testFirstFrameAnchorsTheClockAndNotifiesOnce() {
        let sink = FakeSink()
        var anchors: [CMTime] = []
        var renders = 0
        let feeder = GifSampleFeeder(sink: sink, anchor: { anchors.append($0) }, didEnqueueFirst: { renders += 1 })
        for index in 5 ..< 12 {
            feeder.add(frame(Int64(index)))
            feeder.drain()
        }
        XCTAssertEqual(anchors.count, 1)
        XCTAssertEqual(anchors.first?.value, 5)
        XCTAssertEqual(renders, 1)
    }

    func testNothingIsEnqueuedWhileTheSinkIsNotReadyAndPendingStaysBounded() {
        let sink = FakeSink()
        sink.ready = false
        let feeder = GifSampleFeeder(sink: sink, anchor: { _ in }, didEnqueueFirst: {})
        var added = 0
        while feeder.wantsFrames {
            feeder.add(frame(Int64(added)))
            added += 1
            feeder.drain()
        }
        XCTAssertEqual(added, GifSampleFeeder.pendingCapacity)
        XCTAssertTrue(sink.enqueued.isEmpty)
        sink.ready = true
        feeder.drain()
        XCTAssertEqual(sink.enqueued.count, added)
        XCTAssertTrue(feeder.wantsFrames)
    }

    func testDrainStopsWhenTheSinkFillsUpAndResumesLater() {
        let sink = FakeSink()
        sink.readyAfterEnqueue = false
        let feeder = GifSampleFeeder(sink: sink, anchor: { _ in }, didEnqueueFirst: {})
        feeder.add(frame(0))
        feeder.add(frame(1))
        feeder.drain()
        XCTAssertEqual(sink.enqueued.count, 1)
        sink.ready = true
        feeder.drain()
        XCTAssertEqual(sink.enqueued.count, 2)
    }

    func testFailedSinkIsFlushedAndTheClockAnchoredAgain() {
        let sink = FakeSink()
        var anchors: [Int64] = []
        let feeder = GifSampleFeeder(sink: sink, anchor: { anchors.append($0.value) }, didEnqueueFirst: {})
        feeder.add(frame(0))
        feeder.drain()
        sink.ready = true
        sink.recovery = true
        feeder.add(frame(1))
        feeder.drain()
        XCTAssertEqual(sink.flushes, 1)
        XCTAssertEqual(anchors, [0, 1])
        XCTAssertEqual(sink.enqueued.map { $0.value }, [1])
    }

    func testResetForgetsPendingFramesAndRenderState() {
        let sink = FakeSink()
        sink.ready = false
        var renders = 0
        let feeder = GifSampleFeeder(sink: sink, anchor: { _ in }, didEnqueueFirst: { renders += 1 })
        feeder.add(frame(0))
        feeder.drain()
        feeder.reset()
        XCTAssertTrue(feeder.pending.isEmpty)
        XCTAssertFalse(feeder.hasEnqueued)
        sink.ready = true
        feeder.add(frame(0))
        feeder.drain()
        XCTAssertEqual(renders, 1)
    }

    func testBackgroundQueueFeedingNeverTouchesTheMainThread() {
        let sink = FakeSink()
        var renderCalls = 0
        let feeder = GifSampleFeeder(sink: sink, anchor: { _ in }, didEnqueueFirst: { renderCalls += 1 })
        let queue = DispatchQueue(label: "gif.feed.test")
        let done = expectation(description: "fed")
        queue.async {
            for index in 0 ..< 120 {
                feeder.add(self.frame(Int64(index)))
                feeder.drain()
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(sink.enqueued.count, 120)
        XCTAssertFalse(sink.enqueueThreads.contains(true))
        XCTAssertEqual(renderCalls, 1)
    }
}
