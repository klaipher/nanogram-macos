import LottiePlayer
import Cocoa
import Foundation
import LoomNative
import Postbox
import TelegramCore

import SwiftSignalKit
import CoreMedia
import TelegramMediaPlayer
import MediaDecodeXPC

private let applyQueue = Queue()
private let applyWakeScheduler = GifWakeScheduler(queue: applyQueue.queue)
private let workers = ThreadPool(threadCount: 3, threadPriority: 0.2)

public final class SoftwareVideoLayerFrameManager {
    public static var usesHardwareDecoding: Bool = true
    
    private var dataDisposable = MetaDisposable()
    private let source = Atomic<IsolatedVideoSource?>(value: nil)
    private let openCancelled = Atomic<Bool>(value: false)
    private var sourceFailed = false
    private var path: String?
    private var openGeneration = 0
    private var reopenScheduled = false
    private var failureBackoff = MediaDecodeBackoff(initial: 0.25, maximum: 30)
    private var waitBackoff = MediaDecodeBackoff(initial: 1.0 / 60.0, maximum: 1.0 / 15.0)
    
    private var timeline = GifLoopTimeline()
    private let clock: GifPlaybackClock?
    private var feeder: GifSampleFeeder?
    
    private let account: Account
    private let resource: MediaResource
    private let secondaryResource: MediaResource?
    private let queue: ThreadPoolQueue
    private let layerHolder: SampleBufferLayer
    
    private var rotationAngle: CGFloat = 0.0
    private var aspect: CGFloat = 1.0
    
    private let hintVP9: Bool
    
    public var onRender:(()->Void)?
    public var onFailure:(()->Void)?
    
    @MainActor public init(account: Account, fileReference: FileMediaReference, layerHolder: SampleBufferLayer) {
        var resource = fileReference.media.resource
        var secondaryResource: MediaResource?
        self.hintVP9 = fileReference.media.mimeType == "video/webm"
        for attribute in fileReference.media.attributes {
            if case .Video = attribute {
                if let thumbnail = fileReference.media.videoThumbnails.first {
                    resource = thumbnail.resource
                    secondaryResource = fileReference.media.resource
                }
            }
        }
        
        self.account = account
        self.resource = resource
        self.secondaryResource = secondaryResource
        self.queue = ThreadPoolQueue(threadPool: workers)
        self.layerHolder = layerHolder
        if #available(macOS 14.0, *) {
            self.clock = GifPlaybackClock()
        } else {
            self.clock = nil
        }
        if #available(macOS 14.0, *), let clock = self.clock {
            layerHolder.layer.controlTimebase = clock.timebase
            self.feeder = GifSampleFeeder(sink: layerHolder.layer.sampleBufferRenderer, queue: applyQueue.queue, scheduler: applyWakeScheduler, now: {
                clock.time
            }, isRunning: {
                clock.isPlaying
            }, anchor: { time in
                clock.anchor(at: time)
            }, didEnqueueFirst: { [weak self] in
                Queue.mainQueue().justDispatch {
                    self?.onRender?()
                }
            }, didDrain: { [weak self] in
                self?.poll()
            })
        }
    }
    
    deinit {
        self.dataDisposable.dispose()
        _ = self.openCancelled.swap(true)
    }
    
    public func setPlaying(_ playing: Bool) {
        self.clock?.setPlaying(playing)
        applyQueue.async { [weak self] in
            self?.feeder?.drain()
            self?.poll()
        }
    }
    
    public func start() {
        guard self.clock != nil else {
            Queue.mainQueue().justDispatch { [weak self] in
                self?.onFailure?()
            }
            return
        }
        let secondarySignal: Signal<String?, NoError>
        if let secondaryResource = self.secondaryResource {
            secondarySignal = self.account.postbox.mediaBox.resourceData(secondaryResource, option: .complete(waitUntilFetchStatus: false))
                |> map { data -> String? in
                    if data.complete {
                        return data.storagePath
                    } else {
                        return nil
                    }
            }
        } else {
            secondarySignal = .single(nil)
        }
        
        let firstReady: Signal<String, NoError> = combineLatest(
            self.account.postbox.mediaBox.resourceData(self.resource, option: .complete(waitUntilFetchStatus: false)),
            secondarySignal
            )
            |> mapToSignal { first, second -> Signal<String, NoError> in
                if let second = second {
                    return .single(second)
                } else if first.complete {
                    return .single(first.storagePath)
                } else {
                    return .complete()
                }
            }
        
        self.dataDisposable.set((firstReady |> deliverOn(applyQueue)).start(next: { [weak self] path in
            self?.open(path: path)
        }))
    }
    
    private func open(path: String) {
        self.path = path
        self.openGeneration += 1
        let generation = self.openGeneration
        let openCancelled = self.openCancelled
        IsolatedVideoSource.open(path: path, hardware: SoftwareVideoLayerFrameManager.usesHardwareDecoding && !self.hintVP9, capacity: 3, isCancelled: { openCancelled.with { $0 } }) { [weak self] source in
            applyQueue.async {
                guard let strongSelf = self, generation == strongSelf.openGeneration else {
                    return
                }
                if let source {
                    strongSelf.sourceFailed = false
                    strongSelf.resetTimeline()
                    let _ = strongSelf.source.swap(source)
                    strongSelf.poll()
                } else if strongSelf.source.with({ $0 == nil }) {
                    strongSelf.sourceDidFail()
                }
            }
        }
    }
    
    private func resetTimeline() {
        self.feeder?.restart()
        self.timeline.reset()
        self.waitBackoff.reset()
    }
    
    private func sourceDidFail() {
        self.sourceFailed = true
        let _ = self.source.swap(nil)
        self.timeline.reset()
        self.waitBackoff.reset()
        let hadRendered = self.feeder?.hasEnqueued ?? false
        self.feeder?.reset(removeImage: hadRendered)
        if hadRendered {
            Queue.mainQueue().justDispatch { [weak self] in
                self?.onFailure?()
            }
        }
        self.scheduleReopen()
    }
    
    private func scheduleReopen() {
        guard !self.reopenScheduled, self.path != nil, !self.openCancelled.with({ $0 }) else {
            return
        }
        self.reopenScheduled = true
        delay(self.failureBackoff.next(), onQueue: applyQueue.queue, closure: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.reopenScheduled = false
            if strongSelf.sourceFailed, let path = strongSelf.path {
                strongSelf.open(path: path)
            }
        })
    }
    
    private var polling = false
    
    private func poll() {
        guard let feeder = self.feeder, feeder.wantsFrames, !self.polling, !self.sourceFailed, let source = self.source.with({ $0 }) else {
            return
        }
        self.polling = true
        let offset = self.timeline.offset
        self.queue.addTask(ThreadPoolTask { [weak self] state in
            if state.cancelled.with({ $0 }) {
                applyQueue.async {
                    self?.polling = false
                }
                return
            }
            guard self != nil else {
                return
            }
            let result = source.takeFrame()
            var frame: MediaTrackFrame?
            var rawFrame: (pts: CMTime, duration: CMTime)?
            if case let .value(decoded) = result {
                rawFrame = (decoded.pts, decoded.duration)
                frame = isolatedMediaTrackFrame(decoded, offset: offset, filterFrames: source.filterFrames, formats: source.formats)
            }
            let rotationAngle = CGFloat(source.info.rotationRadians)
            let aspect = CGFloat(source.info.sampleAspectRatio)
            applyQueue.async {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.polling = false
                guard strongSelf.source.with({ $0 === source }) else {
                    strongSelf.poll()
                    return
                }
                strongSelf.rotationAngle = rotationAngle
                strongSelf.aspect = aspect
                switch result {
                case .value:
                    strongSelf.waitBackoff.reset()
                    if let frame, let rawFrame {
                        strongSelf.timeline.note(pts: rawFrame.pts, duration: rawFrame.duration)
                        strongSelf.feeder?.add(frame)
                        strongSelf.feeder?.drain()
                        strongSelf.poll()
                    } else {
                        strongSelf.sourceDidFail()
                    }
                case .end:
                    if strongSelf.timeline.completeLoop() {
                        strongSelf.failureBackoff.reset()
                        strongSelf.poll()
                    } else {
                        strongSelf.sourceDidFail()
                    }
                case .failed:
                    strongSelf.sourceDidFail()
                case .waiting:
                    delay(strongSelf.waitBackoff.next(), onQueue: applyQueue.queue, closure: { [weak strongSelf] in
                        strongSelf?.poll()
                    })
                }
            }
        })
    }
}
