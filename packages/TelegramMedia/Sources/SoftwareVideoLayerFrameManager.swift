import Cocoa
import Foundation
import TGUIKit
import Postbox
import TelegramCore

import SwiftSignalKit
import CoreMedia
import TelegramMediaPlayer
import MediaDecodeXPC

private let applyQueue = Queue()
private let workers = ThreadPool(threadCount: 3, qos: .utility)
private var nextWorker = 0

public final class SoftwareVideoLayerFrameManager {
    public static var usesHardwareDecoding: Bool = true
    
    private var dataDisposable = MetaDisposable()
    private let source = Atomic<IsolatedVideoSource?>(value: nil)
    private let openCancelled = Atomic<Bool>(value: false)
    private var sourceFailed = false
    private var path: String?
    private var pathDimensions: PixelDimensions?
    private var hardwareSlot: HardwareDecoderSlot?
    private var openGeneration = 0
    private var reopenScheduled = false
    private var hasRendered = false
    private var failureBackoff = MediaDecodeBackoff(initial: 0.25, maximum: 30)
    private var waitBackoff = MediaDecodeBackoff(initial: 1.0 / 60.0, maximum: 1.0 / 15.0)
    
    private var baseTimestamp: Double?
    private var frames: [MediaTrackFrame] = []
    private var minPts: CMTime?
    private var maxPts: CMTime?
    
    private let account: Account
    private let resource: MediaResource
    private let secondaryResource: MediaResource?
    private let queue: ThreadPoolQueue
    private let layerHolder: SampleBufferLayer
    
    private var rotationAngle: CGFloat = 0.0
    private var aspect: CGFloat = 1.0
    
    private let hintVP9: Bool
    private let primaryDimensions: PixelDimensions?
    private let secondaryDimensions: PixelDimensions?
    
    public var onRender:(()->Void)?
    public var onFailure:(()->Void)?
    
    public init(account: Account, fileReference: FileMediaReference, layerHolder: SampleBufferLayer) {
        var resource = fileReference.media.resource
        var secondaryResource: MediaResource?
        var primaryDimensions = fileReference.media.dimensions
        var secondaryDimensions: PixelDimensions?
        self.hintVP9 = fileReference.media.mimeType == "video/webm"
        for attribute in fileReference.media.attributes {
            if case .Video = attribute {
                if let thumbnail = fileReference.media.videoThumbnails.first {
                    resource = thumbnail.resource
                    secondaryResource = fileReference.media.resource
                    secondaryDimensions = primaryDimensions
                    primaryDimensions = thumbnail.dimensions
                }
            }
        }
        self.primaryDimensions = primaryDimensions
        self.secondaryDimensions = secondaryDimensions
        
        nextWorker += 1
        self.account = account
        self.resource = resource
        self.secondaryResource = secondaryResource
        self.queue = ThreadPoolQueue(threadPool: workers)
        self.layerHolder = layerHolder
    }
    
    deinit {
        self.dataDisposable.dispose()
        _ = self.openCancelled.swap(true)
    }
    
    public func start() {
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
        
        let firstReady: Signal<(String, Bool), NoError> = combineLatest(
            self.account.postbox.mediaBox.resourceData(self.resource, option: .complete(waitUntilFetchStatus: false)),
            secondarySignal
            )
            |> mapToSignal { first, second -> Signal<(String, Bool), NoError> in
                if let second = second {
                    return .single((second, true))
                } else if first.complete {
                    return .single((first.storagePath, false))
                } else {
                    return .complete()
                }
            }
        
        self.dataDisposable.set((firstReady |> deliverOn(applyQueue)).start(next: { [weak self] path, isSecondary in
            guard let strongSelf = self else {
                return
            }
            strongSelf.open(path: path, dimensions: isSecondary ? strongSelf.secondaryDimensions : strongSelf.primaryDimensions)
        }))
    }
    
    private func open(path: String, dimensions: PixelDimensions?) {
        self.path = path
        self.pathDimensions = dimensions
        self.openGeneration += 1
        let generation = self.openGeneration
        let openCancelled = self.openCancelled
        self.hardwareSlot = nil
        var hardware = false
        if SoftwareVideoLayerFrameManager.usesHardwareDecoding {
            let options = GifTileHardwareDecoding.decoderOptions(width: dimensions.map { Int($0.width) }, height: dimensions.map { Int($0.height) }, hintVP9: self.hintVP9)
            self.hardwareSlot = options.slot
            hardware = options.slot != nil
        }
        IsolatedVideoSource.open(path: path, hardware: hardware, capacity: 3, isCancelled: { openCancelled.with { $0 } }) { [weak self] source in
            applyQueue.async {
                guard let strongSelf = self, generation == strongSelf.openGeneration else {
                    return
                }
                if let source {
                    strongSelf.sourceFailed = false
                    strongSelf.resetTimeline()
                    let _ = strongSelf.source.swap(source)
                } else if strongSelf.source.with({ $0 == nil }) {
                    strongSelf.sourceDidFail()
                }
            }
        }
    }
    
    private func resetTimeline() {
        self.frames.removeAll()
        self.baseTimestamp = nil
        self.minPts = nil
        self.maxPts = nil
        self.waitBackoff.reset()
    }
    
    private func sourceDidFail() {
        self.sourceFailed = true
        let _ = self.source.swap(nil)
        self.resetTimeline()
        if self.hasRendered {
            self.hasRendered = false
            self.layerHolder.layer.flushAndRemoveImage()
            DispatchQueue.main.async { [weak self] in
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
                strongSelf.open(path: path, dimensions: strongSelf.pathDimensions)
            }
        })
    }
    
    public func tick(timestamp: Double) {
        applyQueue.async {
            if self.baseTimestamp == nil && !self.frames.isEmpty {
                self.baseTimestamp = timestamp
            }
            
            if let baseTimestamp = self.baseTimestamp {
                let due = GifTileFrameSchedule.framesToEnqueue(self.frames, baseTimestamp: baseTimestamp, timestamp: timestamp)
                if due.consumedCount > 0 {
                    self.frames.removeFirst(due.consumedCount)
                    if self.layerHolder.layer.status == .failed {
                        self.layerHolder.layer.flush()
                    }
                    for frame in due.enqueue {
                        self.layerHolder.layer.enqueue(frame.sampleBuffer)
                    }
                    self.hasRendered = true
                    DispatchQueue.main.async {
                        self.onRender?()
                    }
                }
            }
            
            self.poll()
        }
    }
    
    private var polling = false
    
    private func poll() {
        if self.frames.count < 2 && !self.polling, !self.sourceFailed, let source = self.source.with({ $0 }) {
            self.polling = true
            let minPts = self.minPts
            let maxPts = self.maxPts
            self.queue.addTask(ThreadPoolTask { [weak self] state in
                if state.cancelled.with({ $0 }) {
                    applyQueue.async {
                        self?.polling = false
                    }
                    return
                }
                if self != nil {
                    let result = source.readFrame(maxPts: maxPts)
                    let frameAndLoop: (MediaTrackFrame?, CGFloat, CGFloat, Bool)? = (result.0, result.1, result.2, result.3)
                    let failed = result.4
                    let hadLoop = result.3
                    
                    applyQueue.async {
                        if let strongSelf = self {
                            strongSelf.polling = false
                            guard strongSelf.source.with({ $0 === source }) else {
                                strongSelf.poll()
                                return
                            }
                            if let (_, rotationAngle, aspect, _) = frameAndLoop {
                                strongSelf.rotationAngle = rotationAngle
                                strongSelf.aspect = aspect
                            }
                            var noFrame = false
                            if let frame = frameAndLoop?.0 {
                                if strongSelf.minPts == nil || CMTimeCompare(strongSelf.minPts!, frame.position) < 0 {
                                    var position = CMTimeAdd(frame.position, frame.duration)
                                    for _ in 0 ..< 1 {
                                        position = CMTimeAdd(position, frame.duration)
                                    }
                                    strongSelf.minPts = position
                                }
                                strongSelf.frames.append(frame)
                                strongSelf.frames.sort(by: { lhs, rhs in
                                    if CMTimeCompare(lhs.position, rhs.position) < 0 {
                                        return true
                                    } else {
                                        return false
                                    }
                                })
                                //print("add frame at \(CMTimeGetSeconds(frame.position))")
                                //let positions = strongSelf.frames.map { CMTimeGetSeconds($0.position) }
                                //print("frames: \(positions)")
                            } else {
                                noFrame = true
                                //print("not adding frames")
                            }
                            if hadLoop {
                                strongSelf.maxPts = strongSelf.minPts
                                strongSelf.minPts = nil
                                strongSelf.failureBackoff.reset()
                                //print("loop at \(strongSelf.minPts)")
                            }
                            if failed {
                                strongSelf.sourceDidFail()
                            } else if noFrame && !hadLoop {
                                delay(strongSelf.waitBackoff.next(), onQueue: applyQueue.queue, closure: { [weak strongSelf] in
                                    strongSelf?.poll()
                                })
                            } else {
                                strongSelf.waitBackoff.reset()
                                strongSelf.poll()
                            }
                        }
                    }
                }
            })
        }
    }
}
