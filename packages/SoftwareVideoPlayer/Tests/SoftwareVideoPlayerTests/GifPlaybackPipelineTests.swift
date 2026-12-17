import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
import TelegramMediaPlayer
@testable import SoftwareVideoPlayer

private func makeFrame(pts: CMTime, duration: CMTime) throws -> MediaTrackFrame {
    var pixelBuffer: CVPixelBuffer?
    XCTAssertEqual(CVPixelBufferCreate(nil, 4, 4, kCVPixelFormatType_32BGRA, nil, &pixelBuffer), kCVReturnSuccess)
    let buffer = try XCTUnwrap(pixelBuffer)
    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample)
    return MediaTrackFrame(type: .video, sampleBuffer: try XCTUnwrap(sample), resetDecoder: false, decoded: true)
}

/// Fake sink: only for the paths a real layer cannot be driven into on demand (not ready, failed).
private final class FakeSink: GifSampleSink {
    var ready = true
    var recovery = false
    var enqueued: [CMTime] = []
    var enqueueThreads: [Bool] = []
    var flushes = 0
    var readyAfterEnqueue = true
    var armCalls = 0
    var stopCalls = 0
    var block: (() -> Void)?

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

    func startRequestingMediaData(on queue: DispatchQueue, _ block: @escaping @Sendable () -> Void) {
        armCalls += 1
        self.block = block
    }

    func stopRequestingMediaData() {
        stopCalls += 1
        block = nil
    }
}

private let testQueue = DispatchQueue(label: "gif.feeder.test")

private let testScheduler = GifWakeScheduler(queue: testQueue)

private func makeFeeder(sink: GifSampleSink, clock: GifPlaybackClock? = nil, scheduler: GifWakeScheduler = testScheduler, anchor: @escaping (CMTime) -> Void = { _ in }, didEnqueueFirst: @escaping () -> Void = {}, didDrain: @escaping () -> Void = {}) -> GifSampleFeeder {
    return GifSampleFeeder(sink: sink, queue: testQueue, scheduler: scheduler, now: { clock?.time ?? .zero }, isRunning: { clock?.isPlaying ?? false }, anchor: { time in
        clock?.anchor(at: time)
        anchor(time)
    }, didEnqueueFirst: didEnqueueFirst, didDrain: didDrain)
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
                let now = CMTime(value: Int64(tick), timescale: Int32(clamping: displayRate))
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

    func testLoopUsesDurationRegardlessOfFirstTimestamp() {
        for start: Int64 in [-12, -2, 0, 5] {
            var timeline = GifLoopTimeline()
            let duration = CMTime(value: 1, timescale: 25)
            for loop: Int64 in 0 ..< 3 {
                for index: Int64 in 0 ..< 2 {
                    let placed = timeline.note(pts: CMTime(value: start + index, timescale: 25), duration: duration)
                    XCTAssertEqual(CMTimeCompare(placed, CMTime(value: start + index + loop * 2, timescale: 25)), 0)
                }
                XCTAssertTrue(timeline.completeLoop())
            }
        }
    }

    func testEarlyWakeDoesNotRearmTheTimerInsideTheSameWindow() {
        testQueue.sync {
            let scheduler = GifWakeScheduler(queue: testQueue)
            let start = DispatchTime.now() + 100
            weak var again: GifSampleFeeder?
            let feeder = makeFeeder(sink: FakeSink(), scheduler: scheduler, didDrain: {
                if let again { scheduler.schedule(again, at: start + 0.001) }
            })
            again = feeder
            scheduler.schedule(feeder, at: start)
            withExtendedLifetime(feeder) {
                scheduler.fire(at: start)
                XCTAssertEqual(scheduler.armedDue, start + GifWakeScheduler.window)
            }
        }
    }

    func testReschedulingAFeederPreservesEarlierDeadlineOfAnotherTile() {
        testQueue.sync {
            let scheduler = GifWakeScheduler(queue: testQueue)
            let start = DispatchTime.now() + 100
            weak var again: GifSampleFeeder?
            let first = makeFeeder(sink: FakeSink(), scheduler: scheduler, didDrain: {
                if let again { scheduler.schedule(again, at: start + 0.5) }
            })
            again = first
            let second = makeFeeder(sink: FakeSink(), scheduler: scheduler)
            let deadline = start + 0.08
            scheduler.schedule(first, at: start)
            scheduler.schedule(second, at: deadline)
            withExtendedLifetime((first, second)) {
                scheduler.fire(at: start)
                XCTAssertEqual(scheduler.armedDue, deadline)
            }
        }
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

    private func frame(_ index: Int64) throws -> MediaTrackFrame {
        try makeFrame(pts: CMTime(value: index, timescale: 30), duration: duration)
    }

    func testFramesAreEnqueuedInPresentationOrderWithTheirOwnTimestamps() throws {
        let sink = FakeSink()
        let feeder = makeFeeder(sink: sink)
        feeder.add(try frame(2))
        feeder.add(try frame(0))
        feeder.add(try frame(1))
        feeder.drain()
        XCTAssertEqual(sink.enqueued.map { $0.value }, [0, 1, 2])
        XCTAssertTrue(feeder.pending.isEmpty)
    }

    func testFirstFrameAnchorsTheClockAndNotifiesOnce() throws {
        let sink = FakeSink()
        var anchors: [CMTime] = []
        var renders = 0
        let feeder = makeFeeder(sink: sink, anchor: { anchors.append($0) }, didEnqueueFirst: { renders += 1 })
        for index in 5 ..< 8 {
            feeder.add(try frame(Int64(index)))
            feeder.drain()
        }
        XCTAssertEqual(anchors.count, 1)
        XCTAssertEqual(anchors.first?.value, 5)
        XCTAssertEqual(renders, 1)
    }

    func testNothingIsEnqueuedWhileTheSinkIsNotReadyAndPendingStaysBounded() throws {
        let sink = FakeSink()
        sink.ready = false
        let feeder = makeFeeder(sink: sink)
        var added = 0
        while feeder.wantsFrames {
            feeder.add(try frame(Int64(added)))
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

    func testDrainStopsWhenTheSinkFillsUpAndResumesLater() throws {
        let sink = FakeSink()
        sink.readyAfterEnqueue = false
        let feeder = makeFeeder(sink: sink)
        feeder.add(try frame(0))
        feeder.add(try frame(1))
        feeder.drain()
        XCTAssertEqual(sink.enqueued.count, 1)
        sink.ready = true
        feeder.drain()
        XCTAssertEqual(sink.enqueued.count, 2)
    }

    func testFailedSinkIsFlushedAndTheClockAnchoredAgain() throws {
        let sink = FakeSink()
        var anchors: [Int64] = []
        let feeder = makeFeeder(sink: sink, anchor: { anchors.append($0.value) })
        feeder.add(try frame(0))
        feeder.drain()
        sink.ready = true
        sink.recovery = true
        feeder.add(try frame(1))
        feeder.drain()
        XCTAssertEqual(sink.flushes, 1)
        XCTAssertEqual(anchors, [0, 1])
        XCTAssertEqual(sink.enqueued.map { $0.value }, [1])
    }

    func testResetForgetsPendingFramesAndRenderState() throws {
        let sink = FakeSink()
        sink.ready = false
        var renders = 0
        let feeder = makeFeeder(sink: sink, didEnqueueFirst: { renders += 1 })
        feeder.add(try frame(0))
        feeder.drain()
        feeder.reset()
        XCTAssertTrue(feeder.pending.isEmpty)
        XCTAssertFalse(feeder.hasEnqueued)
        XCTAssertFalse(feeder.isArmed)
        sink.ready = true
        feeder.add(try frame(0))
        feeder.drain()
        XCTAssertEqual(renders, 1)
    }

    func testReadyCallbackIsArmedOnlyWhileFramesWaitForANotReadyLayer() throws {
        let sink = FakeSink()
        sink.ready = false
        let feeder = makeFeeder(sink: sink)
        feeder.drain()
        XCTAssertEqual(sink.armCalls, 0, "nothing pending: never armed")
        feeder.add(try frame(0))
        feeder.drain()
        feeder.drain()
        XCTAssertEqual(sink.armCalls, 1, "armed once while a frame waits")
        XCTAssertTrue(feeder.isArmed)
        sink.ready = true
        let block = try XCTUnwrap(sink.block)
        block()
        XCTAssertEqual(sink.enqueued.count, 1)
        XCTAssertFalse(feeder.isArmed, "the callback that finds nothing left disarms itself")
        XCTAssertEqual(sink.stopCalls, 1)
    }

    func testBackgroundQueueFeedingNeverTouchesTheMainThread() throws {
        let sink = FakeSink()
        var renderCalls = 0
        let feeder = makeFeeder(sink: sink, didEnqueueFirst: { renderCalls += 1 })
        let frames = try (0 ..< 3).map { try frame(Int64($0)) }
        let done = expectation(description: "fed")
        testQueue.async {
            for frame in frames {
                feeder.add(frame)
                feeder.drain()
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(sink.enqueued.count, 3)
        XCTAssertFalse(sink.enqueueThreads.contains(true))
        XCTAssertEqual(renderCalls, 1)
    }
}

/// Real AVSampleBufferDisplayLayer, real CMTimebase, real pixel buffers.
@available(macOS 14.0, *)
final class GifSampleFeederLayerTests: XCTestCase {
    private let duration = CMTime(value: 1, timescale: 30)

    private func frame(_ index: Int64) throws -> MediaTrackFrame {
        try makeFrame(pts: CMTime(value: index, timescale: 30), duration: duration)
    }

    func testIdleFeederDoesNotSpinTheReadyCallbackWhileANaiveCallbackDoes() throws {
        let layer = AVSampleBufferDisplayLayer()
        let clock = try XCTUnwrap(GifPlaybackClock())
        layer.controlTimebase = clock.timebase

        let naive = NSLock()
        var naiveCount = 0
        layer.requestMediaDataWhenReady(on: testQueue) {
            naive.lock()
            naiveCount += 1
            naive.unlock()
        }
        Thread.sleep(forTimeInterval: 0.5)
        layer.stopRequestingMediaData()
        naive.lock()
        let naiveTotal = naiveCount
        naive.unlock()
        XCTAssertGreaterThan(naiveTotal, 20, "premise: a callback that enqueues nothing is re-invoked at once")

        let drains = NSLock()
        var drainCount = 0
        let feeder = makeFeeder(sink: layer.sampleBufferRenderer, clock: clock, didDrain: {
            drains.lock()
            drainCount += 1
            drains.unlock()
        })
        testQueue.sync {
            feeder.drain()
            XCTAssertFalse(feeder.isArmed)
        }
        Thread.sleep(forTimeInterval: 1.0)
        drains.lock()
        XCTAssertEqual(drainCount, 0)
        drains.unlock()
        XCTAssertEqual(layer.status, .unknown)
    }

    func testQueuedFramesStayWithinTheLookaheadBoundAndAllReachTheLayerAsTimePasses() throws {
        let layer = AVSampleBufferDisplayLayer()
        let clock = try XCTUnwrap(GifPlaybackClock())
        layer.controlTimebase = clock.timebase
        clock.setPlaying(true)
        let lock = NSLock()
        var maxAhead = 0
        var feeder: GifSampleFeeder?
        let created = try (0 ..< 24).map { try frame(Int64($0)) }
        let built = makeFeeder(sink: layer.sampleBufferRenderer, clock: clock, didDrain: {
            lock.lock()
            maxAhead = max(maxAhead, feeder?.queuedAhead ?? 0)
            lock.unlock()
        })
        feeder = built
        testQueue.sync {
            for item in created {
                built.add(item)
            }
            built.drain()
            XCTAssertLessThanOrEqual(built.queuedAhead, GifSampleFeeder.lookaheadCapacity)
            XCTAssertGreaterThan(built.pending.count, 0, "later frames wait instead of piling up in the layer")
        }
        let deadline = Date().addingTimeInterval(5)
        var remaining = Int.max
        while Date() < deadline && remaining > 0 {
            Thread.sleep(forTimeInterval: 0.05)
            testQueue.sync {
                remaining = built.pending.count
                XCTAssertLessThanOrEqual(built.queuedAhead, GifSampleFeeder.lookaheadCapacity)
            }
        }
        XCTAssertEqual(remaining, 0)
        XCTAssertNotEqual(layer.status, .failed)
        XCTAssertGreaterThan(clock.time.seconds, 0.4, "the timebase kept running while the frames were fed")
    }

    func testRestartFlushesQueuedFutureFramesAndAnchorsTheTimebaseAgain() throws {
        let layer = AVSampleBufferDisplayLayer()
        let clock = try XCTUnwrap(GifPlaybackClock())
        layer.controlTimebase = clock.timebase
        let feeder = makeFeeder(sink: layer.sampleBufferRenderer, clock: clock)
        try testQueue.sync {
            for index in 0 ..< 3 {
                feeder.add(try makeFrame(pts: CMTime(value: 1000 + Int64(index), timescale: 30), duration: duration))
            }
            feeder.drain()
            XCTAssertTrue(feeder.hasEnqueued)
            XCTAssertEqual(clock.time.seconds, 1000.0 / 30.0, accuracy: 0.001)

            feeder.restart()
            XCTAssertFalse(feeder.hasEnqueued)
            XCTAssertEqual(feeder.queuedAhead, 0)
            XCTAssertNotEqual(layer.status, .failed)
            XCTAssertFalse(layer.requiresFlushToResumeDecoding)

            feeder.add(try frame(0))
            feeder.drain()
        }
        // A real layer is not ready for a moment after a flush: the new frame waits on the armed ready callback.
        let deadline = Date().addingTimeInterval(3)
        var anchored = false
        while !anchored && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
            testQueue.sync {
                anchored = feeder.pending.isEmpty
            }
        }
        XCTAssertTrue(anchored, "the frame of the new timeline reached the layer")
        XCTAssertEqual(clock.time.seconds, 0, accuracy: 0.001, "re-anchored to the new timeline")
        testQueue.sync {
            XCTAssertFalse(feeder.isArmed)
        }
    }

    /// L1: a wake that was due for the timeline before a re-open must not stand in for the first wait of the new one.
    /// Real layer, real timebase; the old timeline leaves a wake 30 s away, the new one needs a wake within 0.1 s.
    func testReopenDoesNotInheritTheStaleWakeOfThePreviousTimeline() throws {
        let layer = AVSampleBufferDisplayLayer()
        let clock = try XCTUnwrap(GifPlaybackClock())
        layer.controlTimebase = clock.timebase
        clock.setPlaying(true)
        let feeder = makeFeeder(sink: layer.sampleBufferRenderer, clock: clock)
        try testQueue.sync {
            feeder.add(try frame(0))
            feeder.add(try makeFrame(pts: CMTime(value: 30, timescale: 1), duration: duration))
            feeder.drain()
            XCTAssertEqual(feeder.pending.count, 1, "the far frame waits for a wake about 30 s away")
            feeder.restart()
            for index in 0 ..< 8 {
                feeder.add(try frame(Int64(index)))
            }
            feeder.drain()
        }
        let deadline = Date().addingTimeInterval(3)
        var remaining = Int.max
        while remaining > 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
            testQueue.sync {
                remaining = feeder.pending.count
            }
        }
        XCTAssertEqual(remaining, 0, "the frames held back after the re-open were fed by their own wake")
        XCTAssertNotEqual(layer.status, .failed)
    }

    /// L2: thirty tiles of 30 fps content on one scheduler wake the queue at most about once per coalescing window, not
    /// once per frame per tile (900 a second before).
    func testManyTilesShareOneWakeTimer() throws {
        let scheduler = GifWakeScheduler(queue: testQueue)
        let tiles = 30
        let frames = 60
        var layers: [AVSampleBufferDisplayLayer] = []
        var clocks: [GifPlaybackClock] = []
        var feeders: [GifSampleFeeder] = []
        for _ in 0 ..< tiles {
            let layer = AVSampleBufferDisplayLayer()
            let clock = try XCTUnwrap(GifPlaybackClock())
            layer.controlTimebase = clock.timebase
            clocks.append(clock)
            layers.append(layer)
            feeders.append(makeFeeder(sink: layer.sampleBufferRenderer, clock: clock, scheduler: scheduler))
        }
        let created = try (0 ..< frames).map { try frame(Int64($0)) }
        let start = Date()
        testQueue.sync {
            for (index, feeder) in feeders.enumerated() {
                for item in created {
                    feeder.add(item)
                }
                clocks[index].setPlaying(true)
                feeder.drain()
            }
        }
        let deadline = Date().addingTimeInterval(8)
        var remaining = Int.max
        while remaining > 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            testQueue.sync {
                remaining = feeders.reduce(0) { $0 + $1.pending.count }
            }
        }
        let elapsed = Date().timeIntervalSince(start)
        var wakes = 0
        testQueue.sync {
            wakes = scheduler.wakeCount
        }
        XCTAssertEqual(remaining, 0, "every frame reached its layer")
        for layer in layers {
            XCTAssertNotEqual(layer.status, .failed)
        }
        let perSecond = Double(wakes) / max(elapsed, 0.1)
        print("GifWakeScheduler: \(tiles) tiles, \(wakes) wakes in \(elapsed) s = \(perSecond)/s (unshared: \(tiles * 30)/s)")
        XCTAssertLessThanOrEqual(perSecond, 1.0 / GifWakeScheduler.window + 20)
        XCTAssertGreaterThan(wakes, 0)
    }
}
