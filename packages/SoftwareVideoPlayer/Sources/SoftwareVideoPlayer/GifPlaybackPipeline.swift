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
}

extension AVSampleBufferDisplayLayer: GifSampleSink {
    var needsRecovery: Bool {
        return self.status == .failed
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

final class GifSampleFeeder {
    static let pendingCapacity = 3

    private let sink: GifSampleSink
    private let anchor: (CMTime) -> Void
    private let didEnqueueFirst: () -> Void
    private(set) var pending: [MediaTrackFrame] = []
    private var anchored = false
    private(set) var hasEnqueued = false

    init(sink: GifSampleSink, anchor: @escaping (CMTime) -> Void, didEnqueueFirst: @escaping () -> Void) {
        self.sink = sink
        self.anchor = anchor
        self.didEnqueueFirst = didEnqueueFirst
    }

    var wantsFrames: Bool {
        return self.pending.count < GifSampleFeeder.pendingCapacity
    }

    func add(_ frame: MediaTrackFrame) {
        let index = self.pending.firstIndex(where: { CMTimeCompare(frame.position, $0.position) < 0 }) ?? self.pending.count
        self.pending.insert(frame, at: index)
    }

    func drain() {
        while !self.pending.isEmpty {
            if self.sink.needsRecovery {
                self.sink.flush()
                self.anchored = false
            }
            guard self.sink.isReadyForMoreMediaData else {
                return
            }
            let frame = self.pending.removeFirst()
            if !self.anchored {
                self.anchored = true
                self.anchor(frame.position)
            }
            self.sink.enqueue(frame.sampleBuffer)
            if !self.hasEnqueued {
                self.hasEnqueued = true
                self.didEnqueueFirst()
            }
        }
    }

    func reset() {
        self.pending.removeAll()
        self.anchored = false
        self.hasEnqueued = false
    }
}
