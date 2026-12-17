import Foundation
import AVFoundation
import CoreMedia
import TelegramMediaPlayer

struct GifLoopTimeline {
    private(set) var offset: CMTime = .zero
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
        if CMTimeCompare(end, loopEnd) > 0 {
            loopEnd = end
        }
        return CMTimeAdd(pts, offset)
    }

    mutating func completeLoop() -> Bool {
        guard CMTimeCompare(loopEnd, .zero) > 0 else {
            return false
        }
        offset = CMTimeAdd(offset, loopEnd)
        loopEnd = .zero
        loopsCompleted += 1
        return true
    }

    mutating func reset() {
        offset = .zero
        loopEnd = .zero
        loopsCompleted = 0
    }
}

protocol GifSampleSink: AnyObject {
    var isReadyForMoreMediaData: Bool { get }
    var needsRecovery: Bool { get }
    func enqueue(_ sampleBuffer: CMSampleBuffer)
    func flush()
    func startRequestingMediaData(on queue: DispatchQueue, _ block: @escaping () -> Void)
    func stopRequestingMediaData()
}

extension AVSampleBufferDisplayLayer: GifSampleSink {
    var needsRecovery: Bool {
        return self.status == .failed
    }

    func startRequestingMediaData(on queue: DispatchQueue, _ block: @escaping () -> Void) {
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

/// Feeds decoded frames to a display layer. Every method runs on `queue`.
///
/// - The layer's ready callback is armed only while decoded frames wait for a layer that is not ready.
///   AVFoundation re-invokes the callback at once while the layer stays ready, so a callback that finds nothing to
///   enqueue must disarm itself (otherwise every tile spins the shared queue).
/// - Frames reach the layer only while fewer than `lookaheadCapacity` frames are queued ahead of the timebase and
///   the next one is at most `lookahead` seconds ahead, which bounds the decoded frames a tile keeps resident.
final class GifSampleFeeder {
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
    private(set) var isArmed = false
    private var wakeScheduled = false

    init(sink: GifSampleSink, queue: DispatchQueue, now: @escaping () -> CMTime, isRunning: @escaping () -> Bool, anchor: @escaping (CMTime) -> Void, didEnqueueFirst: @escaping () -> Void, didDrain: @escaping () -> Void = {}) {
        self.sink = sink
        self.queue = queue
        self.now = now
        self.isRunning = isRunning
        self.anchor = anchor
        self.didEnqueueFirst = didEnqueueFirst
        self.didDrain = didDrain
    }

    var wantsFrames: Bool {
        return self.pending.count < GifSampleFeeder.pendingCapacity
    }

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
                self.queuedPositions.removeAll(where: { CMTimeCompare($0, current) <= 0 })
                let ahead = CMTimeGetSeconds(CMTimeSubtract(head.position, current))
                if self.queuedPositions.count >= GifSampleFeeder.lookaheadCapacity, let oldest = self.queuedPositions.first {
                    waitForLookahead = CMTimeGetSeconds(CMTimeSubtract(oldest, current))
                    break
                } else if ahead > GifSampleFeeder.lookahead {
                    waitForLookahead = ahead - GifSampleFeeder.lookahead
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
        }
    }

    /// Drops everything queued: the next frame anchors the timebase again. The layer keeps the image it shows.
    func restart() {
        if self.hasEnqueued {
            self.sink.flush()
        }
        self.reset()
    }

    func reset() {
        self.pending.removeAll()
        self.queuedPositions.removeAll()
        self.anchored = false
        self.hasEnqueued = false
        self.setArmed(false)
    }

    func stop() {
        self.setArmed(false)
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
    private func scheduleWake(after seconds: Double) {
        guard !self.wakeScheduled, self.isRunning() else {
            return
        }
        self.wakeScheduled = true
        self.queue.asyncAfter(deadline: .now() + max(seconds, 0.001)) { [weak self] in
            guard let self else {
                return
            }
            self.wakeScheduled = false
            self.handleReady()
        }
    }
}
