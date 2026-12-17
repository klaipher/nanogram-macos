import Foundation
import CoreVideo
import Accelerate

/// Intermediate-frame scratch for scaled WebM conversion. Bounded to `capacity` buffers; when full the least recently
/// given buffer is evicted, so a size that is no longer in use cannot block the sizes that are. Everything is
/// released after `idleTrimAfter` seconds without use (one pending timer at most) and on memory pressure.
final class MediaDecodeScratchPool: @unchecked Sendable {
    static let shared: MediaDecodeScratchPool = {
        let pool = MediaDecodeScratchPool(capacity: 2)
        pool.observeMemoryPressure()
        return pool
    }()

    private let lock = NSLock()
    private let capacity: Int
    private let byteLimit = 16 * 1024 * 1024
    private let idleTrimAfter: TimeInterval
    private var buffers: [Data] = []
    private var lastUse: CFAbsoluteTime = 0
    private var trimScheduled = false
    private let schedule: (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private var pressureSource: DispatchSourceMemoryPressure?

    init(capacity: Int, idleTrimAfter: TimeInterval = 5, schedule: @escaping (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, block in
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: block)
    }) {
        self.capacity = capacity
        self.idleTrimAfter = idleTrimAfter
        self.schedule = schedule
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return buffers.count
    }

    var residentBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return buffers.reduce(0) { $0 + $1.count }
    }

    func take(count: Int) -> Data {
        lock.lock()
        lastUse = CFAbsoluteTimeGetCurrent()
        if let index = buffers.firstIndex(where: { $0.count == count }) {
            let buffer = buffers.remove(at: index)
            lock.unlock()
            return buffer
        }
        lock.unlock()
        return Data(count: count)
    }

    /// At most one idle timer is pending, however many buffers come back: it re-arms itself for the remaining idle
    /// time when the pool was used meanwhile, and trims when it was not.
    func give(_ buffer: Data) {
        guard capacity > 0, buffer.count <= byteLimit else { return }
        lock.lock()
        lastUse = CFAbsoluteTimeGetCurrent()
        var remaining = byteLimit - buffer.count
        var keep = 0
        for item in buffers.reversed() {
            guard item.count <= remaining, keep < capacity - 1 else { break }
            remaining -= item.count
            keep += 1
        }
        if keep < buffers.count { buffers.removeFirst(buffers.count - keep) }
        buffers.append(buffer)
        let needsTimer = !trimScheduled
        trimScheduled = true
        lock.unlock()
        if needsTimer {
            scheduleTrim(after: idleTrimAfter)
        }
    }

    func trim() {
        lock.lock()
        buffers.removeAll()
        lock.unlock()
    }

    private func scheduleTrim(after delay: TimeInterval) {
        schedule(delay) { [weak self] in
            self?.trimIfIdle()
        }
    }

    private func trimIfIdle() {
        lock.lock()
        let idle = CFAbsoluteTimeGetCurrent() - lastUse
        if idle < idleTrimAfter {
            lock.unlock()
            scheduleTrim(after: idleTrimAfter - idle)
            return
        }
        trimScheduled = false
        buffers.removeAll()
        lock.unlock()
    }

    fileprivate func observeMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.trim()
        }
        source.resume()
        pressureSource = source
    }
}

public enum MediaDecodePixels {
    private static let warmed: Void = {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer, let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let mapped = MediaDecodeLimits.pixelBuffer(surface) else { return }
        _ = webm(mapped, width: 16, height: 16, bytesPerRow: 64, unpremultiply: true)
    }()

    static func prewarm() { _ = warmed }

    static let alphaPlanarFormat: OSType = 0x76306138

    private static let webmConversion: vImage_YpCbCrToARGB? = {
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240, YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 0)
        var conversion = vImage_YpCbCrToARGB()
        guard let matrix = kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, vImageConvert_YpCbCrToARGB_GenerateConversion(matrix, &range, &conversion, kvImage420Yp8_CbCr8, kvImageARGB8888, 0) == kvImageNoError else { return nil }
        return conversion
    }()

    public static func webm(_ buffer: CVPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
        var result = Data()
        return webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply, into: &result) ? result : nil
    }

    static func webm(_ buffer: CVPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool, into result: inout Data) -> Bool {
        let sourceWidth = CVPixelBufferGetWidth(buffer)
        let sourceHeight = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, width <= 8192, height <= 8192, width <= 4096 * 4096 / height,
              bytesPerRow >= width * 4, bytesPerRow <= 128 * 1024 * 1024 / height,
              sourceWidth > 0, sourceHeight > 0, sourceWidth <= 8192, sourceHeight <= 8192, sourceWidth <= 4096 * 4096 / sourceHeight,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let alpha = format == alphaPlanarFormat
        let packed = format == kCVPixelFormatType_32BGRA
        guard packed || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || alpha else { return false }
        if result.count != bytesPerRow * height {
            result = Data(count: bytesPerRow * height)
        }
        let success = result.withUnsafeMutableBytes { destination -> Bool in
            guard let output = destination.baseAddress else { return false }
            var target = vImage_Buffer(data: output, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
            if packed {
                guard CVPixelBufferGetBytesPerRow(buffer) >= sourceWidth * 4, let bytes = CVPixelBufferGetBaseAddress(buffer) else { return false }
                var source = vImage_Buffer(data: bytes, height: vImagePixelCount(sourceHeight), width: vImagePixelCount(sourceWidth), rowBytes: CVPixelBufferGetBytesPerRow(buffer))
                return vImageScale_ARGB8888(&source, &target, nil, vImage_Flags(kvImageDoNotTile)) == kvImageNoError
            }
            guard CVPixelBufferGetPlaneCount(buffer) == (alpha ? 3 : 2), let yBytes = CVPixelBufferGetBaseAddressOfPlane(buffer, 0), let uvBytes = CVPixelBufferGetBaseAddressOfPlane(buffer, 1),
                  CVPixelBufferGetWidthOfPlane(buffer, 0) == sourceWidth, CVPixelBufferGetHeightOfPlane(buffer, 0) == sourceHeight,
                  CVPixelBufferGetWidthOfPlane(buffer, 1) == (sourceWidth + 1) / 2, CVPixelBufferGetHeightOfPlane(buffer, 1) == (sourceHeight + 1) / 2,
                  CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) >= sourceWidth, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) >= (sourceWidth + 1) / 2 * 2,
                  var conversion = webmConversion else { return false }
            var y = vImage_Buffer(data: yBytes, height: vImagePixelCount(sourceHeight), width: vImagePixelCount(sourceWidth), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
            var uv = vImage_Buffer(data: uvBytes, height: vImagePixelCount((sourceHeight + 1) / 2), width: vImagePixelCount((sourceWidth + 1) / 2), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
            func convert(_ converted: inout vImage_Buffer) -> Bool {
                guard vImageConvert_420Yp8_CbCr8ToARGB8888(&y, &uv, &converted, &conversion, nil, 255, vImage_Flags(kvImageDoNotTile)) == kvImageNoError else { return false }
                if alpha {
                    guard CVPixelBufferGetWidthOfPlane(buffer, 2) == sourceWidth, CVPixelBufferGetHeightOfPlane(buffer, 2) == sourceHeight,
                          CVPixelBufferGetBytesPerRowOfPlane(buffer, 2) >= sourceWidth, let alphaBytes = CVPixelBufferGetBaseAddressOfPlane(buffer, 2)?.assumingMemoryBound(to: UInt8.self) else { return false }
                    var alphaPlane = vImage_Buffer(data: UnsafeMutableRawPointer(alphaBytes), height: vImagePixelCount(sourceHeight), width: vImagePixelCount(sourceWidth), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 2))
                    guard vImageOverwriteChannels_ARGB8888(&alphaPlane, &converted, &converted, 0x8, vImage_Flags(kvImageDoNotTile)) == kvImageNoError else { return false }
                }
                let status = unpremultiply ? vImageUnpremultiplyData_ARGB8888(&converted, &converted, vImage_Flags(kvImageDoNotTile)) : vImagePremultiplyData_ARGB8888(&converted, &converted, vImage_Flags(kvImageDoNotTile))
                guard status == kvImageNoError else { return false }
                var permutation: [UInt8] = [3, 2, 1, 0]
                return vImagePermuteChannels_ARGB8888(&converted, &converted, &permutation, vImage_Flags(kvImageDoNotTile)) == kvImageNoError
            }
            if width == sourceWidth, height == sourceHeight {
                return convert(&target)
            }
            var intermediate = MediaDecodeScratchPool.shared.take(count: sourceWidth * sourceHeight * 4)
            defer { MediaDecodeScratchPool.shared.give(intermediate) }
            return intermediate.withUnsafeMutableBytes { bytes in
                guard let scratch = bytes.baseAddress else { return false }
                var converted = vImage_Buffer(data: scratch, height: vImagePixelCount(sourceHeight), width: vImagePixelCount(sourceWidth), rowBytes: sourceWidth * 4)
                guard convert(&converted) else { return false }
                return vImageScale_ARGB8888(&converted, &target, nil, vImage_Flags(kvImageDoNotTile)) == kvImageNoError
            }
        }
        return success
    }
}
