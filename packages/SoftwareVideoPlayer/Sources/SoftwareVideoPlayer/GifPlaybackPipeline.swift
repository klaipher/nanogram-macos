import Foundation
import AVFoundation
import CoreMedia
import TelegramMediaPlayer

struct GifLoopTimeline {
    private(set) var offset: CMTime = .zero
    private var loopStart: CMTime?
    private var loopEnd: CMTime = .zero
    private(set) var loopsCompleted = 0
    let fallbackDuration: CMTime

    init(fallbackDuration: CMTime = CMTime(value: 1, timescale: 30)) {
        self.fallbackDuration = fallbackDuration
    }

    @discardableResult
    mutating func note(pts: CMTime, duration: CMTime) -> CMTime {
        let length = duration.isNumeric && CMTimeCompare(duration, .zero) > 0 ? duration : fallbackDuration
        let end = CMTimeAdd(pts, length)
        if loopStart == nil || CMTimeCompare(end, loopEnd) > 0 {
            loopEnd = end
        }
        loopStart = loopStart.map { CMTimeMinimum($0, pts) } ?? pts
        return CMTimeAdd(pts, offset)
    }

    mutating func completeLoop() -> Bool {
        guard let start = loopStart, CMTimeCompare(loopEnd, start) > 0 else {
            return false
        }
        offset = CMTimeAdd(offset, CMTimeSubtract(loopEnd, start))
        loopStart = nil
        loopEnd = .zero
        loopsCompleted += 1
        return true
    }

    mutating func reset() {
        offset = .zero
        loopStart = nil
        loopEnd = .zero
        loopsCompleted = 0
    }
}

protocol GifSampleSink: AnyObject {
    var isReadyForMoreMediaData: Bool { get }
    var needsRecovery: Bool { get }
    func enqueue(_ sampleBuffer: CMSampleBuffer)
    func flush()
    func startRequestingMediaData(on queue: DispatchQueue, _ block: @escaping @Sendable () -> Void)
    func stopRequestingMediaData()
}

@available(macOS 14.0, *)
extension AVSampleBufferVideoRenderer: GifSampleSink {
    var needsRecovery: Bool {
        return self.status == .failed
    }

    func startRequestingMediaData(on queue: DispatchQueue, _ block: @escaping @Sendable () -> Void) {
        self.requestMediaDataWhenReady(on: queue, using: block)
    }
}

final class GifPlaybackClock {
    let timebase: CMTimebase

    init?() {
        var created: CMTimebase?
        guard CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &created) == noErr, let created else {
            return nil
        }
        guard CMTimebaseSetTime(created, time: .zero) == noErr, CMTimebaseSetRate(created, rate: 0.0) == noErr else {
            return nil
        }
        self.timebase = created
    }

    func setPlaying(_ playing: Bool) {
        CMTimebaseSetRate(self.timebase, rate: playing ? 1.0 : 0.0)
    }

    var isPlaying: Bool {
        return CMTimebaseGetRate(self.timebase) != 0.0
    }

    var time: CMTime {
        return CMTimebaseGetTime(self.timebase)
    }

    func anchor(at time: CMTime) {
        CMTimebaseSetTime(self.timebase, time: time)
    }
}

/// One timer for all the feeders of a queue. A feeder that holds frames back for the look-ahead bound registers the
/// time it wants to be woken at; the scheduler arms a single timer for the earliest and, when it fires, wakes every
/// feeder due within `window` of it, so N tiles cost at most one wake-up per `window` and not one per frame per tile.
/// Every method runs on `queue`.
final class GifWakeScheduler: @unchecked Sendable {
    static let window: Double = 0.016

    private struct Entry {
        weak var feeder: GifSampleFeeder?
        var due: DispatchTime
    }

    private let queue: DispatchQueue
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var timer: DispatchSourceTimer?
    private(set) var armedDue: DispatchTime?
    private var nextWindow: DispatchTime?
    private(set) var wakeCount = 0

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    deinit {
        self.timer?.cancel()
    }

    func schedule(_ feeder: GifSampleFeeder, at due: DispatchTime) {
        self.entries[ObjectIdentifier(feeder)] = Entry(feeder: feeder, due: due)
        if let armed = self.armedDue, armed <= due {
            return
        }
        self.arm(at: due)
    }

    func cancel(_ feeder: GifSampleFeeder) {
        self.entries.removeValue(forKey: ObjectIdentifier(feeder))
    }

    private func arm(at requested: DispatchTime) {
        let due = max(requested, self.nextWindow ?? requested)
        guard due != self.armedDue else { return }
        let timer: DispatchSourceTimer
        if let existing = self.timer {
            timer = existing
        } else {
            timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.setEventHandler { [weak self] in
                self?.fire()
            }
            timer.resume()
            self.timer = timer
        }
        self.armedDue = due
        timer.schedule(deadline: due, repeating: .never, leeway: .milliseconds(2))
    }

    func fire(at now: DispatchTime = .now()) {
        self.armedDue = nil
        self.wakeCount += 1
        let horizon = now + GifWakeScheduler.window
        self.nextWindow = horizon
        var woken: [GifSampleFeeder] = []
        for (key, entry) in self.entries where entry.due <= horizon {
            self.entries.removeValue(forKey: key)
            if let feeder = entry.feeder {
                woken.append(feeder)
            }
        }
        self.entries = self.entries.filter { $0.value.feeder != nil }
        if let next = self.entries.values.lazy.map({ $0.due }).min() {
            self.arm(at: next)
        }
        for feeder in woken {
            feeder.wakeFired()
        }
    }
}

/// Feeds decoded frames to a display layer. Every method runs on `queue`.
///
/// - The layer's ready callback is armed only while decoded frames wait for a layer that is not ready.
///   AVFoundation re-invokes the callback at once while the layer stays ready, so a callback that finds nothing to
///   enqueue must disarm itself (otherwise every tile spins the shared queue).
/// - Frames reach the layer only while fewer than `lookaheadCapacity` frames are queued ahead of the timebase and
///   the next one is at most `lookahead` seconds ahead, which bounds the decoded frames a tile keeps resident. A frame
///   within `GifWakeScheduler.window` of its time counts as shown, because the shared wake may come that much early.
final class GifSampleFeeder: @unchecked Sendable {
    static let pendingCapacity = 3
    static let lookaheadCapacity = 3
    static let lookahead: Double = 0.150

    private let sink: GifSampleSink
    private let queue: DispatchQueue
    private let now: () -> CMTime
    private let isRunning: () -> Bool
    private let anchor: (CMTime) -> Void
    private let didEnqueueFirst: () -> Void
    private let didDrain: () -> Void
    private(set) var pending: [MediaTrackFrame] = []
    private var queuedPositions: [CMTime] = []
    private var anchored = false
    private(set) var hasEnqueued = false
    /// Test aid: internal, read through `@testable`.
    private(set) var isArmed = false
    private let scheduler: GifWakeScheduler

    init(sink: GifSampleSink, queue: DispatchQueue, scheduler: GifWakeScheduler, now: @escaping () -> CMTime, isRunning: @escaping () -> Bool, anchor: @escaping (CMTime) -> Void, didEnqueueFirst: @escaping () -> Void, didDrain: @escaping () -> Void = {}) {
        self.sink = sink
        self.queue = queue
        self.scheduler = scheduler
        self.now = now
        self.isRunning = isRunning
        self.anchor = anchor
        self.didEnqueueFirst = didEnqueueFirst
        self.didDrain = didDrain
    }

    deinit {
        if self.isArmed {
            self.sink.stopRequestingMediaData()
        }
    }

    var wantsFrames: Bool {
        return self.pending.count < GifSampleFeeder.pendingCapacity
    }

    /// Test aid: internal, read through `@testable`.
    var queuedAhead: Int {
        return self.queuedPositions.count
    }

    func add(_ frame: MediaTrackFrame) {
        let index = self.pending.firstIndex(where: { CMTimeCompare(frame.position, $0.position) < 0 }) ?? self.pending.count
        self.pending.insert(frame, at: index)
    }

    func drain() {
        var waitForLookahead: Double?
        while let head = self.pending.first {
            if self.sink.needsRecovery {
                self.sink.flush()
                self.anchored = false
                self.queuedPositions.removeAll()
            }
            guard self.sink.isReadyForMoreMediaData else {
                self.setArmed(true)
                return
            }
            if self.anchored {
                let current = self.now()
                let shown = CMTimeAdd(current, CMTime(seconds: GifWakeScheduler.window, preferredTimescale: 1000))
                self.queuedPositions.removeAll(where: { CMTimeCompare($0, shown) <= 0 })
                let ahead = CMTimeGetSeconds(CMTimeSubtract(head.position, current))
                if self.queuedPositions.count >= GifSampleFeeder.lookaheadCapacity, let oldest = self.queuedPositions.first {
                    waitForLookahead = CMTimeGetSeconds(CMTimeSubtract(oldest, shown))
                    break
                } else if ahead > GifSampleFeeder.lookahead + GifWakeScheduler.window {
                    waitForLookahead = ahead - GifSampleFeeder.lookahead - GifWakeScheduler.window
                    break
                }
            }
            self.pending.removeFirst()
            if !self.anchored {
                self.anchored = true
                self.anchor(head.position)
            }
            self.queuedPositions.append(head.position)
            self.sink.enqueue(head.sampleBuffer)
            if !self.hasEnqueued {
                self.hasEnqueued = true
                self.didEnqueueFirst()
            }
        }
        self.setArmed(false)
        if let wait = waitForLookahead {
            self.scheduleWake(after: wait)
        } else {
            self.scheduler.cancel(self)
        }
    }

    /// Drops everything queued: the next frame anchors the timebase again. The layer keeps the image it shows.
    func restart() {
        if self.hasEnqueued {
            self.sink.flush()
        }
        self.reset()
    }

    func reset(removeImage: Bool = false) {
        self.scheduler.cancel(self)
        self.pending.removeAll()
        self.queuedPositions.removeAll()
        self.anchored = false
        self.hasEnqueued = false
        self.setArmed(false)
        if removeImage {
            if #available(macOS 14.0, *), let renderer = self.sink as? AVSampleBufferVideoRenderer {
                renderer.flush(removingDisplayedImage: true, completionHandler: nil)
            } else {
                self.sink.flush()
            }
        }
    }

    private func handleReady() {
        self.drain()
        self.didDrain()
    }

    private func setArmed(_ armed: Bool) {
        guard armed != self.isArmed else {
            return
        }
        self.isArmed = armed
        if armed {
            self.sink.startRequestingMediaData(on: self.queue) { [weak self] in
                self?.handleReady()
            }
        } else {
            self.sink.stopRequestingMediaData()
        }
    }

    /// Wake-up for frames held back by the look-ahead bound; a paused timebase wakes through the next `drain()`.
    /// The wake goes through the shared scheduler. `reset()` and `restart()` cancel it, so a wake that was due for the
    /// timeline before a re-open can never stand in for the first wait of the new one.
    private func scheduleWake(after seconds: Double) {
        guard self.isRunning() else {
            self.scheduler.cancel(self)
            return
        }
        self.scheduler.schedule(self, at: .now() + max(seconds, 0.001))
    }

    fileprivate func wakeFired() {
        self.handleReady()
    }
}
