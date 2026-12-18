import UniformTypeIdentifiers
import ImageDecodeXPC
import Foundation
import AppKit
import TelegramMediaUtils
import ImageIO
import CoreServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramMedia
import TelegramTheme
import CoreMedia


public func transformOutgoingMessageMedia(postbox: Postbox, network: Network, reference: AnyMediaReference, opportunistic: Bool) -> Signal<AnyMediaReference?, NoError> {
    switch reference.media {
    case let file as TelegramMediaFile:
        let signal = Signal<MediaResourceData, NoError> { subscriber in
            let fetch = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: MediaResourceUserContentType(file: file), reference: reference.resourceReference(file.resource), statsCategory: .file).start()
            let dataSignal = postbox.mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: true))
            let data = dataSignal.start(next: { next in
                subscriber.putNext(next)
                if next.complete {
                    subscriber.putCompletion()
                }
            })
            return ActionDisposable {
                fetch.dispose()
                data.dispose()
            }
        }
        let result: Signal<MediaResourceData, NoError> = opportunistic ? (signal |> take(1)) : signal
        return result |> mapToSignal { data -> Signal<AnyMediaReference?, NoError> in
            if data.complete {
                let buildSignal: Signal<AnyMediaReference?, NoError> = makeTransformedOutgoingFileSignal(postbox: postbox, file: file, data: data)
                let queue: Queue = Queue(queue: ImageDecodeClient.synchronousQueue)
                return buildSignal |> runOn(queue)
            } else if opportunistic {
                return .single(nil)
            } else {
                return .complete()
            }
        }
    default:
        return .single(nil)
    }
}

private func makeTransformedOutgoingFileSignal(postbox: Postbox, file: TelegramMediaFile, data: MediaResourceData) -> Signal<AnyMediaReference?, NoError> {
    return Signal<AnyMediaReference?, NoError> { subscriber in
        let resource = file.resource as? LocalFileReferenceMediaResource
        var size = resource?.size
        if resource == nil {
            size = Int64(data.size)
        }
        let thumbedFile = resource?.localFilePath ?? data.storagePath
        let thumbnail: Signal<CGImage?, NoError>
        if file.mimeType.hasPrefix("image/") {
            var thumbImage: CGImage?
            if let thumbData = MediaBoxContent.read(path: thumbedFile) {
                let options = NSMutableDictionary()
                options.setValue(320 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
                if let imageSource = remoteImageSourceCreateWithData(thumbData as CFData, nil) {
                    thumbImage = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options)
                }
            }
            thumbnail = .single(thumbImage)
        } else if file.mimeType.hasPrefix("video/") {
            thumbnail = outgoingVideoThumbnail(resource: file.resource, path: thumbedFile, mimeType: file.mimeType)
            |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
        } else {
            thumbnail = .single(nil)
        }
        let fileSize = Int64(size ?? 0)
        return thumbnail.start(next: { thumbImage in
            if let image = thumbImage {
                let options = NSMutableDictionary()
                options.setValue(320 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
                let colorQuality: Float = 0.2
                options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
                let mutableData: CFMutableData = NSMutableData() as CFMutableData
                if let colorDestination = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, options) {
                    CGImageDestinationSetProperties(colorDestination, nil)
                    CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                    if CGImageDestinationFinalize(colorDestination) {
                        let thumbnailResource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: false)
                        postbox.mediaBox.storeResourceData(thumbnailResource.id, data: mutableData as Data)
                        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(image.size), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                        let updatedFile = file.withUpdatedSize(fileSize).withUpdatedPreviewRepresentations([representation])
                        subscriber.putNext(AnyMediaReference.standalone(media: updatedFile))
                        return
                    }
                }
            }
            subscriber.putNext(AnyMediaReference.standalone(media: file.withUpdatedSize(fileSize)))
        }, completed: subscriber.putCompletion)
    }
}
