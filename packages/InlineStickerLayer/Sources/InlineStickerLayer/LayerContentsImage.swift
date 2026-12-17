import AppKit
import IOSurface

/// Turns layer contents (a CGImage or a BGRA IOSurface) into a CGImage on the CPU: the surface is locked read-only
/// and its bytes are copied, so there is no GPU readback and no CIContext. A `Cache` skips the copy while the surface
/// has not been written to since (IOSurfaceGetSeed).
public enum LayerContentsImage {
    public final class Cache {
        private var surfaceID: IOSurfaceID = 0
        private var seed: UInt32 = 0
        private var image: CGImage?

        public init() {
        }

        public func make(from contents: Any) -> CGImage? {
            let object = contents as AnyObject
            guard CFGetTypeID(object) == IOSurfaceGetTypeID() else {
                return LayerContentsImage.make(from: contents)
            }
            guard let surface = LayerContentsImage.checkedCast(contents, to: IOSurface.self) else {
                return nil
            }
            let id = IOSurfaceGetID(surface)
            let currentSeed = IOSurfaceGetSeed(surface)
            if let image = self.image, self.surfaceID == id, self.seed == currentSeed {
                return image
            }
            let image = LayerContentsImage.make(from: surface)
            self.surfaceID = id
            self.seed = currentSeed
            self.image = image
            return image
        }
    }

    fileprivate static func checkedCast<T>(_ value: Any, to type: T.Type) -> T? {
        return value as? T
    }

    public static func make(from contents: Any) -> CGImage? {
        let object = contents as AnyObject
        let typeID = CFGetTypeID(object)
        if typeID == CGImage.typeID {
            return checkedCast(contents, to: CGImage.self)
        }
        if typeID == IOSurfaceGetTypeID() {
            guard let surface = checkedCast(contents, to: IOSurface.self) else {
                return nil
            }
            return make(from: surface)
        }
        return nil
    }

    /// Only 32-bit BGRA surfaces (what the animation decoders produce); anything else returns nil.
    public static func make(from surface: IOSurface) -> CGImage? {
        let width = IOSurfaceGetWidth(surface)
        let height = IOSurfaceGetHeight(surface)
        guard width > 0, height > 0, IOSurfaceGetPixelFormat(surface) == 0x42475241 /* 'BGRA' */ else {
            return nil
        }
        guard IOSurfaceLock(surface, .readOnly, nil) == kIOReturnSuccess else {
            return nil
        }
        defer {
            IOSurfaceUnlock(surface, .readOnly, nil)
        }
        let base = IOSurfaceGetBaseAddress(surface)
        let bytesPerRow = IOSurfaceGetBytesPerRow(surface)
        let rowBytes = width * 4
        guard bytesPerRow >= rowBytes else {
            return nil
        }
        let data = Data(bytes: base, count: bytesPerRow * height)
        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        let colorSpace = surfaceColorSpace(surface) ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func surfaceColorSpace(_ surface: IOSurface) -> CGColorSpace? {
        guard let value = IOSurfaceCopyValue(surface, kIOSurfaceColorSpace as CFString) else {
            return nil
        }
        return CGColorSpace(propertyListPlist: value)
    }
}
