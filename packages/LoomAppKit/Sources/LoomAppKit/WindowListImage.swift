import CoreGraphics
import Foundation

public func windowListCreateImage(_ screenBounds: CGRect, _ listOption: CGWindowListOption, _ windowID: CGWindowID, _ imageOption: CGWindowImageOption) -> CGImage? {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
        return nil
    }
    typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    return unsafeBitCast(symbol, to: Create.self)(screenBounds, listOption.rawValue, windowID, imageOption.rawValue)?.takeRetainedValue()
}
