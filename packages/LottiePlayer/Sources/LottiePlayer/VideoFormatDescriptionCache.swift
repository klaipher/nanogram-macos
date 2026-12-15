import Foundation
import CoreMedia
import CoreVideo

/// One `CMVideoFormatDescription` per track instead of one per frame. Creating it reads the IOSurface properties (IOKit mach IPC), which
/// showed up as 500+ ms per scroll trace. The description is reused while the pixel format, size and colour attachments stay the same,
/// and re-created when any of them change (new codec, new dimensions, filtered buffer).
public final class VideoFormatDescriptionCache {
    struct Key: Equatable {
        let width: Int
        let height: Int
        let pixelFormat: OSType
        let primaries: String?
        let transfer: String?
        let matrix: String?
        let chromaTop: String?
        let chromaBottom: String?
    }

    private let lock = NSLock()
    private var key: Key?
    private var format: CMVideoFormatDescription?

    public init() {}

    static func key(for imageBuffer: CVImageBuffer) -> Key {
        func attachment(_ name: CFString) -> String? {
            CVBufferCopyAttachment(imageBuffer, name, nil) as? String
        }
        return Key(width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer), pixelFormat: CVPixelBufferGetPixelFormatType(imageBuffer),
                   primaries: attachment(kCVImageBufferColorPrimariesKey), transfer: attachment(kCVImageBufferTransferFunctionKey), matrix: attachment(kCVImageBufferYCbCrMatrixKey),
                   chromaTop: attachment(kCVImageBufferChromaLocationTopFieldKey), chromaBottom: attachment(kCVImageBufferChromaLocationBottomFieldKey))
    }

    public func reset() {
        lock.lock()
        key = nil
        format = nil
        lock.unlock()
    }

    public func formatDescription(for imageBuffer: CVImageBuffer) -> CMVideoFormatDescription? {
        let current = Self.key(for: imageBuffer)
        lock.lock()
        defer { lock.unlock() }
        if let format, key == current {
            return format
        }
        var created: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescriptionOut: &created) == noErr, let created else {
            return nil
        }
        key = current
        format = created
        return created
    }
}
