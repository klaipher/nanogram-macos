import XCTest
import AppKit
@testable import LottiePlayer

private final class SimulatedFrame: RenderedFrame {
    let frame: Int32
    let duration: TimeInterval
    let key = LottieAnimationEntryKey(key: .bundle("simulated"), size: CGSize(width: 8, height: 8), backingScale: 1)

    init(frame: Int32, duration: TimeInterval) {
        self.frame = frame
        self.duration = duration
    }

    var data: Data? { return nil }
    func releaseData() {}
    var image: CGImage? { return nil }
    var surface: LottieFrameSurface? { return nil }
    var backingScale: Int { return 1 }
    var size: NSSize { return NSSize(width: 8, height: 8) }
    var mirror: Bool { return false }
    var bytesPerRow: Int { return 32 }
}

private final class SimulatedContainer: RenderContainer {
    let frameCount: Int32
    let contentFps: Int
    let skippable: Bool
    private(set) var decodeCount = 0

    init(frameCount: Int32, contentFps: Int, skippable: Bool) {
        self.frameCount = frameCount
        self.contentFps = contentFps
        self.skippable = skippable
    }

    func decode(_ index: Int32) -> SimulatedFrame {
        self.decodeCount += 1
        return SimulatedFrame(frame: index, duration: 1.0 / Double(self.contentFps))
    }

    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        return frame < self.frameCount ? self.decode(frame) : nil
    }

    func cacheFrame(_ previous: RenderedFrame?, _ current: RenderedFrame) {}
    func markFinished() {}
    func setColor(_ color: NSColor, keyPath: String) {}
    var endFrame: Int32 { return self.frameCount }
    var startFrame: Int32 { return 0 }
    var fps: Int { return self.contentFps }
    var mainFps: Int { return self.contentFps }
    var supportsFrameSkipping: Bool { return self.skippable }
}

private final class SimulatedPlayer {
    let container: SimulatedContainer
    let state: RendererState
    private var timeline: LottiePlaybackTimeline?
    private var lastFrame: Int32?
    private var wraps = 0
    private(set) var positions: [(time: Double, position: Int)] = []
    private(set) var displayedCount = 0
    private(set) var displayedFrames: [Int32] = []

    init(frameCount: Int32 = 91, contentFps: Int, skippable: Bool) {
        let container = SimulatedContainer(frameCount: frameCount, contentFps: contentFps, skippable: skippable)
        let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("simulated"), size: CGSize(width: 8, height: 8), backingScale: 1), cachePurpose: .none)
        self.container = container
        self.state = RendererState(cancelled: false, animation: animation, container: container, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: frameCount)
        self.produce()
    }

    private func produce() {
        while self.state.frames.count < 4 {
            let input = self.state.currentFrame
            if input >= self.container.frameCount {
                self.state.wrapProducer(inputFrame: input, canSkip: self.container.skippable)
                continue
            }
            let frame = self.container.decode(input)
            self.state.appendProduced(frame, currentFrame: input, step: 1, canSkip: self.container.skippable)
        }
    }

    func tick(at now: Double) {
        var line = self.timeline ?? LottiePlaybackTimeline(frameDuration: 1.0 / Double(self.container.contentFps))
        let frame = self.state.takeDue(timeline: &line, now: now, canSkip: self.container.skippable, step: 1)
        self.timeline = line
        if let frame = frame {
            if let last = self.lastFrame, frame.frame < last {
                self.wraps += 1
            }
            self.lastFrame = frame.frame
            self.displayedCount += 1
            self.displayedFrames.append(frame.frame)
            self.positions.append((now, self.wraps * Int(self.container.frameCount) + Int(frame.frame)))
        }
        self.produce()
    }
}

private func tickTimes(hz: Double, seconds: Double, hitchEvery: Double? = nil, hitchLength: Double = 0.1) -> [Double] {
    var times: [Double] = []
    var index = 0
    var pendingHitchEnd: Double?
    while true {
        let time = Double(index) / hz
        index += 1
        if time > seconds {
            break
        }
        if let every = hitchEvery, time >= every, time.truncatingRemainder(dividingBy: every) < hitchLength {
            let end = (time - time.truncatingRemainder(dividingBy: every)) + hitchLength
            if pendingHitchEnd != end {
                pendingHitchEnd = end
                times.append(end)
            }
            continue
        }
        times.append(time)
    }
    return times
}

final class LottiePlaybackTimelineTests: XCTestCase {
    private func simulate(contentFps: Int, hz: Double, skippable: Bool, hitchEvery: Double? = nil) -> SimulatedPlayer {
        let player = SimulatedPlayer(contentFps: contentFps, skippable: skippable)
        for time in tickTimes(hz: hz, seconds: 10, hitchEvery: hitchEvery) {
            player.tick(at: time)
        }
        return player
    }

    func testVariableWebPFrameDelaysDoNotUseTheFirstFrameAsAFixedRate() {
        let key = LottieAnimationEntryKey(key: .bundle("animated"), size: CGSize(width: 8, height: 8), backingScale: 1)
        let animation = LottieAnimation(compressed: Data(), key: key, type: .webp, cachePurpose: .none)
        let state = RendererState(cancelled: false, animation: animation, container: nil, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: 3)
        state.withUpdatedFrames([SimulatedFrame(frame: 0, duration: 0.2), SimulatedFrame(frame: 1, duration: 0.05), SimulatedFrame(frame: 2, duration: 0.05)])
        var timeline = LottiePlaybackTimeline(frameDuration: 0.2)
        for (index, time) in [0.0, 0.2, 0.25].enumerated() {
            XCTAssertEqual(state.takeDue(timeline: &timeline, now: time, canSkip: false, step: 1)?.frame, Int32(clamping: index))
        }
    }

    func testAverageSpeedIsExactOnEveryClockForEveryContentRate() {
        for contentFps in [24, 30, 60] {
            for hz in [30.0, 48.0, 50.0, 60.0, 120.0] {
                let player = simulate(contentFps: contentFps, hz: hz, skippable: true)
                guard let last = player.positions.last else {
                    return XCTFail("nothing displayed at \(contentFps) fps on \(hz) Hz")
                }
                let expected = last.time * Double(contentFps)
                XCTAssertEqual(Double(last.position), expected, accuracy: 1.0, "\(contentFps) fps content on a \(hz) Hz clock")
            }
        }
    }

    func testAverageSpeedSurvivesHundredMillisecondHitches() {
        for contentFps in [24, 30, 60] {
            for hz in [30.0, 60.0, 120.0] {
                let player = simulate(contentFps: contentFps, hz: hz, skippable: true, hitchEvery: 1.0)
                guard let last = player.positions.last else {
                    return XCTFail("nothing displayed")
                }
                let expected = last.time * Double(contentFps)
                XCTAssertEqual(Double(last.position), expected, accuracy: 3.0, "\(contentFps) fps content on a \(hz) Hz clock with hitches")
            }
        }
    }

    func testSkippedCachedFramesAreNotDecoded() {
        let player = simulate(contentFps: 60, hz: 30, skippable: true)
        XCTAssertGreaterThan(player.displayedCount, 280)
        XCTAssertLessThanOrEqual(player.container.decodeCount, player.displayedCount + 12)
        for (previous, next) in zip(player.displayedFrames.dropFirst(20), player.displayedFrames.dropFirst(21)) where next > previous {
            XCTAssertEqual(next - previous, 2)
        }
    }

    func testSequentialSourceNeverBurstsOrSkips() {
        let player = simulate(contentFps: 60, hz: 30, skippable: false)
        for (previous, next) in zip(player.displayedFrames, player.displayedFrames.dropFirst()) {
            XCTAssertTrue(next == previous + 1 || next == 0, "frame \(previous) then \(next)")
        }
        XCTAssertLessThanOrEqual(player.container.decodeCount, player.displayedCount + 4)
    }

    func testLoopBoundaryDoesNotDriftOverManyLoops() {
        let player = simulate(contentFps: 60, hz: 30, skippable: true)
        guard let last = player.positions.last else {
            return XCTFail("nothing displayed")
        }
        XCTAssertGreaterThan(last.position, 91 * 5)
        XCTAssertEqual(Double(last.position), last.time * 60, accuracy: 1.0)
    }

    func testLongGapReanchorsInsteadOfJumping() {
        var timeline = LottiePlaybackTimeline(frameDuration: 1.0 / 60.0)
        timeline.didShow(now: 0, advance: 1, skipped: 0)
        XCTAssertEqual(timeline.evaluate(now: 5.0, headAdvance: 1, canSkip: true), .show(lag: 0))
    }

    func testEarlyTickHoldsAndLateTickSkipsOnlyWhenAllowed() {
        var timeline = LottiePlaybackTimeline(frameDuration: 1.0 / 60.0)
        timeline.didShow(now: 0, advance: 1, skipped: 0)
        XCTAssertEqual(timeline.evaluate(now: 1.0 / 60.0, headAdvance: 1, canSkip: true), .show(lag: 0))
        timeline.didShow(now: 1.0 / 60.0, advance: 1, skipped: 0)
        XCTAssertEqual(timeline.evaluate(now: 1.0 / 60.0 + 0.001, headAdvance: 1, canSkip: true), .hold)
        XCTAssertEqual(timeline.evaluate(now: 0.1, headAdvance: 1, canSkip: true), .show(lag: 4))
        XCTAssertEqual(timeline.evaluate(now: 0.1, headAdvance: 1, canSkip: false), .show(lag: 0))
    }

    func testSkipNeverCrossesTheLoopEnd() {
        let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("simulated"), size: CGSize(width: 8, height: 8), backingScale: 1), cachePurpose: .none)
        let container = SimulatedContainer(frameCount: 90, contentFps: 60, skippable: true)
        let state = RendererState(cancelled: false, animation: animation, container: container, frames: [], cachedFrames: [:], currentFrame: 88, startFrame: 0, endFrame: 90)
        state.addFrame(container.decode(87))
        let skipped = state.skipFrames(lag: 10, limit: 89, step: 1)
        XCTAssertEqual(skipped, 0)
        XCTAssertEqual(state.currentFrame, 89)
        XCTAssertEqual(state.frames.count, 1)
    }

    func testPowerSavingHalvesOnlySkippablePlayersAndNeverStacks() {
        for (content, expected) in [(60.0, 30.0), (30.0, 15.0)] {
            let tick = LottiePowerRate.tickDuration(frameDuration: 1 / content, canSkip: true, systemReducesRate: true)
            XCTAssertEqual(1 / tick, expected, accuracy: 0.0001, "\(content) -> \(expected)")
            XCTAssertEqual(LottiePowerRate.tickDuration(frameDuration: 1 / content, canSkip: true, systemReducesRate: false), 1 / content)
        }
        for content in [60.0, 30.0] {
            XCTAssertEqual(LottiePowerRate.tickDuration(frameDuration: 1 / content, canSkip: false, systemReducesRate: true), 1 / content, "non-skippable players are never slowed")
        }
    }

    func testNonSkippableSoundPlayerShowsEveryFrameOnTimeUnderPowerSaving() {
        let player = SimulatedPlayer(contentFps: 30, skippable: false)
        let tick = LottiePowerRate.tickDuration(frameDuration: 1.0 / 30.0, canSkip: false, systemReducesRate: true)
        for time in tickTimes(hz: 1 / tick, seconds: 2) {
            player.tick(at: time)
        }
        XCTAssertEqual(player.positions.count, 60, accuracy: 1)
        for (index, entry) in player.positions.enumerated() {
            XCTAssertEqual(Double(entry.position), entry.time * 30, accuracy: 1.0, "frame \(index) is on time")
        }
    }

    func testHalfRateKeepsContentSpeed() {
        let player = SimulatedPlayer(contentFps: 60, skippable: true)
        for time in tickTimes(hz: 30, seconds: 10) {
            player.tick(at: time)
        }
        guard let last = player.positions.last else {
            return XCTFail("nothing displayed")
        }
        XCTAssertEqual(Double(last.position), last.time * 60, accuracy: 1.0)
    }

    func testFrameAdvanceDoesNotOverflowNearEnd() {
        let player = SimulatedPlayer(contentFps: 30, skippable: true)
        player.state.setStride(8)
        player.state.appendProduced(SimulatedFrame(frame: 0, duration: 1.0 / 30.0), currentFrame: Int32.max - 1, step: 2, canSkip: true)
        XCTAssertEqual(player.state.currentFrame, Int32.max)
    }

    func testFrameSteppingAlignsToMultiplesOfTheStep() {
        XCTAssertEqual(LottieFrameStepping.aligned(0, step: 3), 0)
        XCTAssertEqual(LottieFrameStepping.aligned(1, step: 3), 3)
        XCTAssertEqual(LottieFrameStepping.aligned(2, step: 3), 3)
        XCTAssertEqual(LottieFrameStepping.aligned(3, step: 3), 3)
        XCTAssertEqual(LottieFrameStepping.aligned(5, step: 2), 6)
        XCTAssertEqual(LottieFrameStepping.aligned(7, step: 1), 7)
        XCTAssertEqual(LottieFrameStepping.aligned(7, step: 0), 7)
    }

    func testProducerContentStepsAreEvenWithAFrameStepAboveOne() {
        for step in [Int32(2), 3, 4] {
            for stride in 1 ... 4 {
                let frameCount = Int32(400)
                let container = SimulatedContainer(frameCount: frameCount, contentFps: 60, skippable: true)
                let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("stepping"), size: CGSize(width: 8, height: 8), backingScale: 1), cachePurpose: .none)
                let state = RendererState(cancelled: false, animation: animation, container: container, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: frameCount)
                state.setStride(stride)
                var produced: [Int32] = []
                for _ in 0 ..< 12 {
                    let input = state.currentFrame
                    let aligned = LottieFrameStepping.aligned(input, step: step)
                    produced.append(aligned)
                    state.appendProduced(container.decode(aligned), currentFrame: aligned, step: step, canSkip: true)
                }
                let steps = Set(zip(produced.dropFirst(), produced).map { $0 - $1 })
                XCTAssertEqual(steps, [step * Int32(clamping: stride)], "step \(step) stride \(stride): \(produced)")
            }
        }
    }
}
