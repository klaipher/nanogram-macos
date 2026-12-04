import Foundation
import CoreGraphics
import ImageDecodeXPC
import Mozjpeg

enum SentPhotoThumbnail {
    static func wideGamutImage(data: Data, maxPixelSize: CGFloat, client: ImageDecodeClient = .shared) -> CGImage? {
        guard jpegPreservesWideGamut(), maxPixelSize.isFinite, maxPixelSize >= 1, maxPixelSize <= CGFloat(ImageDecodeLimits.maximumSide) else {
            return nil
        }
        guard let image = isolatedCGImage(data: data, maxPixelSize: Int(maxPixelSize), client: client, preservingSourceColorSpace: true, preservingSourceBitDepth: true), !image.bitmapInfo.contains(.floatComponents) else {
            return nil
        }
        return image
    }
}
