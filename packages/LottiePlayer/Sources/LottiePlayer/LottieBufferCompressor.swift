import Cocoa
import IOSurface
import Compression
import Accelerate
import Postbox
import SwiftSignalKit
import LoomNative
import ApiCredentials
import NanogramRuntime

private let enableDifference = false

private enum WriteResult {
    case success
    case failed
}

private var sharedData:Atomic<[LottieAnimationEntryKey:WeakReference<LottieData>]> = Atomic(value: [:])

let lottieRecentDataCapacity = 24
nonisolated(unsafe) private let recentData: Atomic<LottieRecentList<LottieAnimationEntryKey, LottieData>> = Atomic(value: LottieRecentList(capacity: lottieRecentDataCapacity))

private func flushAndTrim(_ evicted: [LottieData], force: Bool = false) {
    for data in evicted {
        data.queue.async {
            data.flushAndTrim(force: force)
        }
    }
}

func releaseRecentLottieData() {
    var evicted: [LottieData] = []
    _ = recentData.modify { list in
        var list = list
        evicted = list.removeAll()
        return list
    }
    flushAndTrim(evicted, force: true)
}

private struct FrameDst : Codable {
    let offset: Int
    let length: Int
    let finished: Bool
    init(offset: Int, length: Int, finished: Bool) {
        self.offset = offset
        self.length = length
        self.finished = finished
    }
}
private struct DstData : Codable {
    var dest: [Int : FrameDst]
    var fps: Int32
    var startFrame: Int32
    var endFrame: Int32
}


private let version = 72
private let frameCodec = LottieFrameCodec.current

private func decodeDstData(_ data: Data) -> DstData? {
    guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
        return nil
    }
    guard let dest = root["dest"] as? [String: Any], let fps = root["fps"] as? Int, let startFrame = root["startFrame"] as? Int, let endFrame = root["endFrame"] as? Int else {
        return nil
    }
    var result: [Int: FrameDst] = [:]
    result.reserveCapacity(dest.count)
    for (key, value) in dest {
        guard let frame = Int(key), let value = value as? [String: Any], let offset = value["offset"] as? Int, let length = value["length"] as? Int, let finished = value["finished"] as? Bool else {
            return nil
        }
        result[frame] = FrameDst(offset: offset, length: length, finished: finished)
    }
    return DstData(dest: result, fps: Int32(fps), startFrame: Int32(startFrame), endFrame: Int32(endFrame))
}

final class LottieData {
    fileprivate var map:DstData
    fileprivate let bufferSize: Int
    
    private let mapPath: String
    private let dataPath: String
    var isFinished: Bool = false {
        didSet {
            assert(queue.isCurrent())
            _ = finishedFlag.swap(isFinished)
            let cpy = map
            for (key, value) in cpy.dest {
                map.dest[key] = .init(offset: value.offset, length: value.length, finished: isFinished)
            }
            self.save()
        }
    }
    fileprivate let finishedFlag: Atomic<Bool> = Atomic(value: false)
    
    private var readBuffer: UnsafeMutableRawPointer?
    private var readBufferCapacity: Int = 0
    
    private var reader: MediaBoxFileReader?
    private var writer: MediaBoxAppendWriter?
    private var isDirty: Bool = false
    private let key: LottieAnimationEntryKey
    fileprivate let queue: Queue
    
    fileprivate func hasAlreadyFrame(_ frame: Int) -> Bool {
        assert(queue.isCurrent())
        return map.dest[frame] != nil
    }
    fileprivate func readCompressedFrame(frame: Int) -> UnsafeRawBufferPointer? {
        
        self.writer = nil
        assert(queue.isCurrent())
        
        if !isFinished {
            return nil
        }
        
        if let dest = map.dest[frame] {
            let dataReader: MediaBoxFileReader?
            if let reader = self.reader {
                dataReader = reader
            } else {
                dataReader = MediaBoxContent.reader(path: self.dataPath)
                self.reader = dataReader
            }
            
            guard let dataReader = dataReader else {
                self.map.dest.removeAll()
                self.isDirty = true
                return nil
            }
            
            if self.readBufferCapacity < max(dest.length, 1) {
                self.readBuffer = realloc(self.readBuffer, max(dest.length, 1))
                self.readBufferCapacity = max(dest.length, 1)
            }
            guard let readBuffer = self.readBuffer else {
                self.readBufferCapacity = 0
                return nil
            }
            let count = dataReader.read(readBuffer, count: dest.length, at: Int64(dest.offset))
            if count == dest.length {
                return UnsafeRawBufferPointer(start: readBuffer, count: dest.length)
            } else {
                self.map.dest.removeValue(forKey: frame)
                self.isDirty = true
                return nil
            }
        }
        
        return nil
    }
    
    fileprivate func forgetFrame(_ frame: Int) {
        assert(queue.isCurrent())
        if self.map.dest.removeValue(forKey: frame) != nil {
            self.isDirty = true
        }
    }

    private var saveCoalescer = LottieSaveCoalescer()

    private func save() {
        queue.sync {
            self.saveCoalescer.didSave(now: CACurrentMediaTime())
            self.isDirty = false
            let data = try? PropertyListEncoder().encode(self.map)
            if let data = data {
                MediaBoxContent.write(data, to: self.mapPath)
            }
        }
    }
    
    /// LRU eviction and view teardown go through here. The map is a whole-file plist rewrite, so with more animated emoji than
    /// `lottieRecentDataCapacity` the same entry was rewritten on every eviction; saves are coalesced to one per `LottieSaveCoalescer.interval`
    /// (the first one is immediate, later ones run once, one-shot, at the end of the window). `force` (background, memory pressure) saves now.
    fileprivate func flushAndTrim(force: Bool = false) {
        assert(queue.isCurrent())
        if self.isDirty {
            switch self.saveCoalescer.request(now: CACurrentMediaTime(), force: force) {
            case .saveNow:
                self.save()
            case let .saveAfter(delay):
                self.queue.after(delay, { [self] in
                    if self.isDirty {
                        self.save()
                    } else {
                        self.saveCoalescer.didSave(now: CACurrentMediaTime())
                    }
                })
            case .skip:
                break
            }
        }
        self.reader = nil
        self.writer = nil
        free(self.readBuffer)
        self.readBuffer = nil
        self.readBufferCapacity = 0
    }
    
    deinit {
        if isDirty {
            save()
        }
        free(self.readBuffer)
        _ = sharedData.modify { value in
            var value = value
            if value[self.key]?.value == nil {
                value.removeValue(forKey: self.key)
            }
            return value
        }
    }
    
    fileprivate func writeFrame(frame: Int, data:Data) -> WriteResult {
        self.reader = nil
        assert(queue.isCurrent())
        if map.dest[frame] == nil {
            let dataWriter: MediaBoxAppendWriter?
            if let writer = self.writer {
                dataWriter = writer
            } else {
                createLottieCacheFileIfMissing(atPath: self.dataPath)
                dataWriter = MediaBoxAppendWriter.open(path: self.dataPath)
                self.writer = dataWriter
            }
            
            guard let dataWriter = dataWriter, let length = dataWriter.append(data) else {
                return .failed
            }
            var frames = self.map.dest
            frames[frame] = FrameDst(offset: Int(length), length: data.count, finished: isFinished)
            self.map = DstData(dest: frames, fps: self.map.fps, startFrame: self.map.startFrame, endFrame: self.map.endFrame)
            self.isDirty = true
        }

        return .success
    }
    
    
    static var directoryOverride: String?
    
    fileprivate static var directory: String {
        let path = directoryOverride ?? defaultDirectory
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
        return path
    }

    fileprivate static var movedLegacyDirectory = false

    fileprivate static let defaultDirectory: String = {
        let container = ApiEnvironment.containerURL!.path
        let path = container + "/lottie-animations"
        let legacy = container + "/trlottie-animations"
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: legacy) {
            if !fileManager.fileExists(atPath: path), (try? fileManager.moveItem(atPath: legacy, toPath: path)) != nil {
                movedLegacyDirectory = true
            } else {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(atPath: legacy)
                }
            }
        }
        return path + "/"
    }()
    
    
    static func mapPath(_ animation: LottieAnimation, bufferSize: Int) -> String {

        let path = LottieData.directory + animation.cacheKey
        
        return path + "-v\(version)-\(frameCodec.fileTag)-bs\(bufferSize)-lt\(animation.liveTime)-map"
    }
    
    static func dataPath(_ animation: LottieAnimation, bufferSize: Int) -> String {
        let path = LottieData.directory + animation.cacheKey
        
        return path + "-v\(version)-\(frameCodec.fileTag)-bs\(bufferSize)-lt\(animation.liveTime)-data"
    }
    
    init(_ animation: LottieAnimation, bufferSize: Int, queue: Queue) {
        self.queue = queue
        self.mapPath = LottieData.mapPath(animation, bufferSize: bufferSize)
        self.dataPath = LottieData.dataPath(animation, bufferSize: bufferSize)
        self.key = animation.key
        
        
        let deferr:(LottieData)->Void = { data in
            touchLottieCacheFileIfStale(atPath: data.mapPath)
            touchLottieCacheFileIfStale(atPath: data.dataPath)
        }
        
        guard FileManager.default.isReadableFile(atPath: self.mapPath) else {
            self.map = .init(dest: [:], fps: 0, startFrame: 0, endFrame: 0)
            self.bufferSize = bufferSize
            deferr(self)
            return
        }
        
        let stored = MediaBoxContent.read(path: self.mapPath).flatMap { data -> DstData? in
            return decodeDstData(data) ?? (try? PropertyListDecoder().decode(DstData.self, from: data))
        }
        self.map = stored ?? .init(dest: [:], fps: 0, startFrame: 0, endFrame: 0)
        self.bufferSize = bufferSize
        deferr(self)
        
        if !self.map.dest.isEmpty, self.map.dest.filter ({ $0.value.finished }).count == self.map.dest.count {
            self.isFinished = true
            _ = self.finishedFlag.swap(true)
        }
    }
    
    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) {
        self.map.fps = fps
        self.map.startFrame = startFrame
        self.map.endFrame = endFrame
        self.isDirty = true
    }
    
}

private let lzfseQueue = Queue(name: "LZFSE BUFFER Queue", qos: DispatchQoS.default)


struct LottieSurfaceTarget {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let colorSpace: CGColorSpace

    func fits(bufferSize: Int) -> Bool {
        guard width > 0, height > 0, bytesPerRow > 0, width <= bytesPerRow / 4 else { return false }
        let (bytes, overflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        return !overflow && bytes == bufferSize
    }
}

enum LottieCachedFrame {
    case decoded(Data)
    case decodedSurface(LottieFrameSurface)
    case sameAsPrevious
}

final class LottieFileSupplyment {
    fileprivate let bufferSize: Int
    fileprivate let data:LottieData
    fileprivate let queue: Queue
    private let comparesFrames: Bool
    private let claim: LottieFrameClaim
    private var lastCompressed: UnsafeMutableRawPointer?
    private var lastCompressedCapacity: Int = 0
    private var lastCompressedLength: Int = 0
    private var lastCompressedFrame: Int?
    
    deinit {
        free(self.lastCompressed)
        let data = self.data
        data.queue.async {
            data.flushAndTrim()
        }
    }
    
    init(_ animation:LottieAnimation, bufferSize: Int, queue: Queue, comparesFrames: Bool = true) {
        self.comparesFrames = comparesFrames
        self.claim = animation.poolClaim
        let key = animation.key
        let data: LottieData
        if let cached = sharedData.with({ $0[key]?.value }) {
            data = cached
        } else {
            let created = LottieData(animation, bufferSize: bufferSize, queue: queue)
            var registered: LottieData = created
            _ = sharedData.modify { value in
                var value = value
                if let existing = value[key]?.value {
                    registered = existing
                } else {
                    value[key] = WeakReference(value: created)
                }
                return value
            }
            data = registered
        }
        self.data = data
        self.queue = data.queue
        self.bufferSize = bufferSize
        var evicted: [LottieData] = []
        _ = recentData.modify { list in
            var list = list
            evicted = list.use(key, data)
            return list
        }
        flushAndTrim(evicted)
    }
    
    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) {
        queue.sync {
            self.data.initialize(fps: fps, startFrame: startFrame, endFrame: endFrame)
        }

    }
    
    var fps: Int32 {
        var fps: Int32 = 0
        queue.sync {
            fps = self.data.map.fps
        }
        return fps
    }
    var endFrame: Int32 {
        var endFrame: Int32 = 0
        queue.sync {
            endFrame = self.data.map.endFrame
        }
        return endFrame
    }
    var startFrame: Int32 {
        var startFrame: Int32 = 0
        queue.sync {
            startFrame = self.data.map.startFrame
        }
        return startFrame
    }

    func markFinished() {
        _ = self.data.finishedFlag.swap(true)
        queue.async {
            if !self.data.isFinished {
                self.data.isFinished = true
            }
        }
    }
    var isFinished: Bool {
        return self.data.finishedFlag.with { $0 }
    }
    

    
    func addFrame(_ previous: Data?, _ current: (Data, Int32)) {
        queue.async {
            guard !self.data.hasAlreadyFrame(Int(current.1)), current.0.count >= self.bufferSize else {
                return
            }
            let pool = LottieFrameBufferPool.shared
            self.claim.acquire()
            guard let destination = pool.take(self.bufferSize) else {
                return
            }
            let scratch = pool.take(LottieFrameCodec.encodeScratchSize)
            let stored = current.0.withUnsafeBytes { pointer in
                LottieFrameCodec.encode(pointer.baseAddress!.assumingMemoryBound(to: UInt8.self), frameSize: self.bufferSize, into: destination.assumingMemoryBound(to: UInt8.self), scratch: scratch)
            }
            if let scratch {
                pool.give(scratch, size: LottieFrameCodec.encodeScratchSize)
            }
            pool.give(destination, size: self.bufferSize)
            if let stored {
                let _ = self.data.writeFrame(frame: Int(current.1), data: stored)
            }
        }
    }


    func readFrame(previous: Data?, frame: Int) -> Data? {
        switch self.readFrame(previous: previous, frame: frame, previousFrame: nil) {
        case let .decoded(data):
            return data
        case .decodedSurface, .sameAsPrevious, .none:
            return nil
        }
    }
    
    func readFrame(previous: Data?, frame: Int, previousFrame: Int?, surface target: LottieSurfaceTarget? = nil) -> LottieCachedFrame? {
        if !self.data.finishedFlag.with({ $0 }) {
            return nil
        }
        var rendered: LottieCachedFrame? = nil
        queue.sync {
            
            if self.data.isFinished {
                if let compressed = self.data.readCompressedFrame(frame: frame) {
                    let isSameAsPrevious = previousFrame != nil && previousFrame == self.lastCompressedFrame && compressed.count == self.lastCompressedLength && (compressed.count == 0 || memcmp(compressed.baseAddress!, self.lastCompressed!, compressed.count) == 0)
                    if self.comparesFrames && self.lastCompressedCapacity < max(compressed.count, 1) {
                        self.lastCompressed = realloc(self.lastCompressed, max(compressed.count, 1))
                        self.lastCompressedCapacity = max(compressed.count, 1)
                    }
                    if let lastCompressed = self.lastCompressed, let baseAddress = compressed.baseAddress, compressed.count > 0 {
                        memcpy(lastCompressed, baseAddress, compressed.count)
                    }
                    self.lastCompressedLength = compressed.count
                    self.lastCompressedFrame = self.lastCompressed == nil ? nil : frame
                    if isSameAsPrevious {
                        rendered = .sameAsPrevious
                        return
                    }
                    let pool = LottieFrameBufferPool.shared
                    var lease: LottieFrameSurface?
                    if let target, target.fits(bufferSize: bufferSize),
                       let candidate = LottieFrameSurfacePool.shared.lease(width: target.width, height: target.height, bytesPerRow: target.bytesPerRow, colorSpace: target.colorSpace),
                       candidate.surface.bytesPerRow == target.bytesPerRow, candidate.surface.allocationSize >= bufferSize,
                       IOSurfaceLock(candidate.surface, [], nil) == kIOReturnSuccess {
                        lease = candidate
                    }
                    if lease == nil {
                        self.claim.acquire()
                    }
                    guard let buffer = lease?.surface.baseAddress ?? pool.take(bufferSize) else {
                        self.lastCompressedFrame = nil
                        return
                    }
                    let address = buffer.assumingMemoryBound(to: UInt8.self)
                    let scratch = pool.take(LottieFrameCodec.decodeScratchSize)
                    let decoded = LottieFrameCodec.decode(compressed, frameSize: bufferSize, into: address, scratch: scratch)
                    if let scratch {
                        pool.give(scratch, size: LottieFrameCodec.decodeScratchSize)
                    }
                    guard decoded else {
                        if let lease {
                            lease.surface.unlock(options: [], seed: nil)
                        } else {
                            pool.give(buffer, size: bufferSize)
                        }
                        self.lastCompressedFrame = nil
                        self.data.forgetFrame(frame)
                        return
                    }
                    do {
                        if let previous = previous, enableDifference {
                            previous.withUnsafeBytes { pointer in
                                let previousBytes = pointer.baseAddress!.assumingMemoryBound(to: UInt64.self)
                                let uint64Bs = self.bufferSize / 8
                                address.withMemoryRebound(to: UInt64.self, capacity: uint64Bs, { address in
                                    var i = 0
                                    while i < uint64Bs {
                                        address[i] = previousBytes[i] ^ address[i]
                                        i &+= 1
                                    }
                                })
                            }
                        }
                    }
                    if let lease {
                        lease.surface.unlock(options: [], seed: nil)
                        rendered = .decodedSurface(lease)
                    } else {
                        rendered = .decoded(pool.data(wrapping: buffer, count: bufferSize))
                    }
                } else {
                    self.lastCompressedFrame = nil
                }
            }
        }
        return rendered
    }
    
    
}




private final class CacheRemovable {
    init() {
       
    }
    
    fileprivate func start() {
        let signal = Signal<Void, NoError>.single(Void()) |> deliverOn(lzfseQueue) |> then (Signal<Void, NoError>.single(Void()) |> delay(30 * 60, queue: lzfseQueue) |> restart)
        
        
        _ = signal.start(next: {
            self.clean()
        })
    }
    
    private func clean() {
        releaseRecentLottieData()
        cleanLottieCache(directory: LottieData.directory, now: Date(), byteBudget: lottieCacheByteBudget, currentVersionTag: "-v\(version)-")
    }
    
}

let lottieCacheByteBudget: Int64 = 512 * 1024 * 1024

private struct LottieCacheEntry {
    var urls: [URL] = []
    var bytes: Int64 = 0
    var modified: Date = .distantPast
}

func cleanLottieCache(directory: String, now: Date, byteBudget: Int64, currentVersionTag: String? = nil) {
    let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
    guard let fileURLs = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: directory), includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else {
        return
    }
    var entries: [String: LottieCacheEntry] = [:]
    for url in fileURLs {
        let name = url.lastPathComponent
        if let currentVersionTag, !name.contains(currentVersionTag) {
            try? FileManager.default.removeItem(at: url)
            continue
        }
        guard let index = name.range(of: "-lt", options: .backwards) else {
            try? FileManager.default.removeItem(at: url)
            continue
        }
        let tail = name[index.upperBound...]
        guard let until = tail.range(of: "-"), let liveTime = TimeInterval(tail[..<until.lowerBound]) else {
            try? FileManager.default.removeItem(at: url)
            continue
        }
        let values = try? url.resourceValues(forKeys: Set(keys))
        guard let modified = values?.contentModificationDate else {
            continue
        }
        if modified.timeIntervalSince1970 + liveTime < now.timeIntervalSince1970 {
            try? FileManager.default.removeItem(at: url)
            continue
        }
        let group = String(name[..<until.upperBound])
        var entry = entries[group] ?? LottieCacheEntry()
        entry.urls.append(url)
        entry.bytes += Int64(values?.fileSize ?? 0)
        entry.modified = max(entry.modified, modified)
        entries[group] = entry
    }
    var total = entries.values.reduce(Int64(0)) { $0 + $1.bytes }
    guard total > byteBudget else {
        return
    }
    for entry in entries.values.sorted(by: { $0.modified < $1.modified }) {
        if total <= byteBudget {
            break
        }
        for url in entry.urls {
            try? FileManager.default.removeItem(at: url)
        }
        total -= entry.bytes
    }
}
private let cleaner = CacheRemovable()

public func startLottieCacheCleaner() {
    cleaner.start()
}

public func setLottieFrameCacheDirectory(_ path: String?) {
    LottieData.directoryOverride = path
}

@discardableResult
public func prepareLottieFrameCacheDirectory() -> Bool {
    try? FileManager.default.createDirectory(atPath: LottieData.defaultDirectory, withIntermediateDirectories: true, attributes: nil)
    return LottieData.movedLegacyDirectory
}
