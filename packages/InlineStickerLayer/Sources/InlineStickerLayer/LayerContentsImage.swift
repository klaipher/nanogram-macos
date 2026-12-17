import AppKit
import CoreImage
import IOSurface

public enum LayerContentsImage {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    private static func checkedCast<T>(_ value: Any, to type: T.Type) -> T? {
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

    public static func make(from surface: IOSurface) -> CGImage? {
        guard IOSurfaceGetWidth(surface) > 0, IOSurfaceGetHeight(surface) > 0 else {
            return nil
        }
        let colorSpace = surfaceColorSpace(surface) ?? CGColorSpace(name: CGColorSpace.sRGB)
        var options: [CIImageOption: Any] = [:]
        if let colorSpace = colorSpace {
            options[.colorSpace] = colorSpace
        }
        let image = CIImage(ioSurface: surface, options: options)
        guard !image.extent.isEmpty, !image.extent.isInfinite else {
            return nil
        }
        return context.createCGImage(image, from: image.extent, format: .BGRA8, colorSpace: colorSpace)
    }

    private static func surfaceColorSpace(_ surface: IOSurface) -> CGColorSpace? {
        guard let value = IOSurfaceCopyValue(surface, kIOSurfaceColorSpace as CFString) else {
            return nil
        }
        return CGColorSpace(propertyListPlist: value)
    }
}
