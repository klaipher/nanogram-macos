import UniformTypeIdentifiers
import Cocoa
import ImageIO
import CoreServices

public extension CGImage {
    var data: Data? {
        guard let mutableData = CFDataCreateMutable(nil, 0),
            let destination = CGImageDestinationCreateWithData(mutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, self, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
    
    var jpegData: Data? {
        let identifier: CFString
        if #available(macOS 11.0, *) {
            identifier = UTType.jpeg.identifier as CFString
        } else {
            identifier = "public.jpeg" as CFString
        }
        guard let mutableData = CFDataCreateMutable(nil, 0),
            let destination = CGImageDestinationCreateWithData(mutableData, identifier, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, self, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
}
