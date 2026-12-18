import Cocoa
import FoundationUtils
import TelegramCore
import ObjcUtils
import Postbox
import SwiftSignalKit
import AVFoundation
import QuickLook
import TGUIKit
import ImageDecodeXPC
import InAppSettings
import TelegramMediaResources
import TelegramContext
import TelegramUtils
import TelegramTheme
import ChatModeTypes
import TelegramMediaImages
import TelegramMediaUtils
import MediaFetchPolicy
import MediaSenderTypes
import InputView



func audioFileDuration(_ time: CMTime) -> Int {
    guard time.isNumeric else { return 0 }
    let seconds = time.seconds
    guard seconds.isFinite, seconds > 0, let value = Int32(exactly: seconds.rounded(.towardZero)) else { return 0 }
    return Int(value)
}

func orderedMediaEnqueue<Value>(_ operations: [Signal<[Value], NoError>]) -> Signal<[Value], NoError> {
    let requests = Signal<Signal<[Value], NoError>, NoError> { subscriber in
        for operation in operations {
            subscriber.putNext(operation |> take(1))
        }
        subscriber.putCompletion()
        return EmptyDisposable
    }
    return requests
    |> queue
    |> reduceLeft(value: [], f: { $0 + $1 })
}

public class Sender: NSObject {
    
    private static func previewForFile(_ path: String, frame: CGImage?, isSecretRelated: Bool, account: Account, colorQuality: Float? = nil) -> [TelegramMediaImageRepresentation] {
        var preview:[TelegramMediaImageRepresentation] = []
        
//        if isDirectory(path) {
//            let image = NSWorkspace.shared.icon(forFile: path)
//            image.lockFocus()
//            let imageRep = NSBitmapImageRep(focusedViewRect: NSMakeRect(0, 0, image.size.width, image.size.height))
//            image.unlockFocus()
//            
//            let compressedData: Data? = imageRep?.representation(using: .jpeg, properties: [:])
//            if let compressedData = compressedData {
//                let resource = LocalFileMediaResource(fileId: arc4random64())
//                account.postbox.mediaBox.storeResourceData(resource.id, data: compressedData)
//                preview.append(TelegramMediaImageRepresentation(dimensions: image.size, resource: resource))
//            }
//            return preview
//        }
        
        let mimeType = MIMEType(path)
       
        
        if mimeType.hasPrefix("video") {
            
           
            
            let options = NSMutableDictionary()
            options.setValue(320 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)

            let colorQuality: Float = 0.3
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            
            let fullSizeImage: CGImage?
            if let frame = PendingVideoRenders.shared.info(for: path)?.frame, let source = remoteImageSourceCreateWithData(frame as CFData, nil) {
                fullSizeImage = remoteImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary)
            } else {
                fullSizeImage = frame
            }
            
            if let image = fullSizeImage {
                
                let mutableData: CFMutableData = NSMutableData() as CFMutableData
                if let colorDestination = CGImageDestinationCreateWithData(mutableData, MediaImageTypeID.jpeg, 1, options) {
                    CGImageDestinationSetProperties(colorDestination, nil)
                    
                    CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                    if CGImageDestinationFinalize(colorDestination) {
                        let resource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: isSecretRelated)
                        account.postbox.mediaBox.storeResourceData(resource.id, data: mutableData as Data)
                        preview.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(image.size), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                    }
                }
            }
        } else if mimeType.hasPrefix("audio/") {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            var artworkData: Data? = nil
            if let item = AVMetadataItem.metadataItems(from: asset.commonMetadata, filteredByIdentifier: .commonIdentifierArtwork).first, let data = item.dataValue {
                artworkData = data
            }
            if artworkData == nil {
                for format in asset.availableMetadataFormats {
                    let items = asset.metadata(forFormat: format)
                    if let item = items.first(where: { $0.commonKey == .commonKeyArtwork }), let data = item.dataValue {
                        artworkData = data
                        break
                    }
                }
            }

            if let thumbData = artworkData {
                let options = NSMutableDictionary()
                options.setValue(320 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)

                let destQuality: Float = colorQuality ?? 0.7
                options.setObject(destQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)

                let sourceOptions = NSMutableDictionary()
                sourceOptions.setValue(320 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                sourceOptions.setObject(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as NSString)
                sourceOptions.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)

                if let imageSource = remoteImageSourceCreateWithData(thumbData as CFData, sourceOptions) {
                    if let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, sourceOptions) {
                        let mutableData: CFMutableData = NSMutableData() as CFMutableData
                        if let colorDestination = CGImageDestinationCreateWithData(mutableData, MediaImageTypeID.jpeg, 1, options) {
                            CGImageDestinationSetProperties(colorDestination, nil)
                            CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                            if CGImageDestinationFinalize(colorDestination) {
                                let resource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: isSecretRelated)
                                account.postbox.mediaBox.storeResourceData(resource.id, data: mutableData as Data)
                                preview.append(TelegramMediaImageRepresentation(dimensions: image.size.pixel, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                            }
                        }
                    }
                }
            }
        } else if (mimeType.hasPrefix("image") || mimeType.hasSuffix("pdf") && !mimeType.hasPrefix("image/webp")), let thumbData = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            
            let options = NSMutableDictionary()
            options.setValue((colorQuality != nil ? 320 * 2 : 320) as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
            
            let colorQuality: Float = colorQuality ?? 0.7
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)

            let sourceOptions = NSMutableDictionary()
            sourceOptions.setValue(320 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
            sourceOptions.setObject(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as NSString)
            sourceOptions.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
            
            if let imageSource = remoteImageSourceCreateWithData(thumbData as CFData, sourceOptions) {
                let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, sourceOptions)
                if let image = image {
                    
                   let mutableData: CFMutableData = NSMutableData() as CFMutableData
                    
                    if let colorDestination = CGImageDestinationCreateWithData(mutableData, MediaImageTypeID.jpeg, 1, options) {
                        CGImageDestinationSetProperties(colorDestination, nil)
                        CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                        if CGImageDestinationFinalize(colorDestination) {
                            let resource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: isSecretRelated)
                            account.postbox.mediaBox.storeResourceData(resource.id, data: mutableData as Data)
                            preview.append(TelegramMediaImageRepresentation(dimensions: image.size.pixel, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                        }
                    }
                }
                
            }
        }
        return preview
    }

    public static func enqueue(input:ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, disablePreview:Bool = false, linkBelowMessage: Bool = false, largeMedia: Bool? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, mediaPreview: TelegramMediaWebpage? = nil, emptyHandler:(()->Void)? = nil, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, ephemeralBotPeerId: PeerId? = nil) -> Signal<[MessageId?],NoError> {
        return enqueue(input: input, context: context, peerId: peerId, replyId: replyId, threadId: threadId, replyStoryId: replyStoryId, disablePreview: disablePreview, linkBelowMessage: linkBelowMessage, largeMedia: largeMedia, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: sendAsPeerId, mediaPreview: mediaPreview, emptyHandler: emptyHandler, customChatContents: customChatContents, messageEffect: messageEffect, sendPaidMessageStars: sendPaidMessageStars, suggestPost: suggestPost, ephemeralBotPeerId: ephemeralBotPeerId, observedResult: nil)
    }

    public static func enqueue(input:ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, disablePreview:Bool = false, linkBelowMessage: Bool = false, largeMedia: Bool? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, mediaPreview: TelegramMediaWebpage? = nil, emptyHandler:(()->Void)? = nil, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, ephemeralBotPeerId: PeerId? = nil, observedResult: ((Int, [MessageId?]) -> Void)?) -> Signal<[MessageId?],NoError> {
        
        var inset:Int = 0
        let dynamicEmojiOrder = context.stickerSettings.dynamicPackOrder
        
        var input:ChatTextInputState = input
        
        let emojiText = input.inputText.fixed
        if input.attributes.isEmpty {
            input = ChatTextInputState(inputText: input.inputText.trimmed)
        }
        
        
        if FastSettings.isPossibleReplaceEmojies {
            let text = ChatHistoryModelHooks.shared.replaceEmojis(input.attributedString(), input.literalRanges)
            if text != input.attributedString() {
                input = ChatTextInputState(inputText: text.string, selectionRange: 0 ..< text.string.length, attributes: chatTextAttributes(from: text))
            }
        }
        
        var mediaReference: AnyMediaReference? = nil
        
        
        let diceEmojis = ChatHistoryModelHooks.shared.interactiveDiceEmojis(context.appConfiguration)
        if diceEmojis.contains(input.inputText), peerId.namespace != Namespaces.Peer.SecretChat {
            mediaReference = AnyMediaReference.standalone(media: TelegramMediaDice(emoji: input.inputText, value: nil))
            input = ChatTextInputState(inputText: "")
        }
        
        if let media = mediaPreview, !disablePreview {
            mediaReference = AnyMediaReference.standalone(media: media)
        }
        
        
        
        
        let parsingUrlType: ParsingType
        if peerId.namespace != Namespaces.Peer.SecretChat {
            parsingUrlType = [.Hashtags]
        } else {
            parsingUrlType = [.Links, .Hashtags]
        }
        
        

        let mapped = cut_long_message( input.inputText, 4096).compactMap { message -> EnqueueMessage? in
            let subState = input.subInputState(from: NSMakeRange(inset, message.length))
            inset += message.length
            

            var attributes:[MessageAttribute] = [TextEntitiesMessageAttribute(entities: subState.messageTextEntities(parsingUrlType, extractDates: peerId.namespace == Namespaces.Peer.CloudUser))]
            if let date = atDate {
                attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
            }
            if let attr = suggestPost?.attribute {
                attributes.append(attr)
            }
            if disablePreview {
                attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
            }
            if FastSettings.isChannelMessagesMuted(peerId) || silent {
                attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
            }
            if let sendAsPeerId = sendAsPeerId {
                attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
            }
            if let messageEffect {
                attributes.append(EffectMessageAttribute(id: messageEffect.id))
            }
            if let sendPaidMessageStars {
                attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
            }
            attributes.append(WebpagePreviewMessageAttribute(leadingPreview: !linkBelowMessage, forceLargeMedia: largeMedia, isManuallyAdded: false, isSafe: true))

            
           
            if !subState.inputText.isEmpty || mediaReference != nil {
                return .message(text: subState.inputText, attributes: attributes, inlineStickers: subState.inlineMedia, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? subState.upstairCollections : [])
            } else {
                return nil
            }
        }
        
        func observe(_ signal: Signal<[MessageId?], NoError>) -> Signal<[MessageId?], NoError> {
            guard let observedResult else { return signal }
            let expectedCount = mapped.count
            return signal |> map { ids in
                observedResult(expectedCount, ids)
                return ids
            }
        }

        if let customChatContents = customChatContents {
            return observe(customChatContents.enqueueMessages(messages: mapped))
        } else {
            
            if !mapped.isEmpty {
                let inlineMedia = input.inlineMedia.map { $0.key }
                let preparedMessages: Signal<[EnqueueMessage], NoError>
                if atDate == nil, suggestPost == nil, replyStoryId == nil {
                    if let ephemeralBotPeerId {
                        preparedMessages = .single(ephemeralBotCommand(botPeerId: ephemeralBotPeerId, text: input.inputText).apply(to: mapped))
                    } else if mayContainTypedEphemeralBotCommand(input.inputText) {
                        let text = input.inputText
                        preparedMessages = context.engine.peers.peerCommands(id: peerId) |> take(1) |> map { commands in
                            return resolveEphemeralBotCommand(text: text, peerCommands: commands)?.apply(to: mapped) ?? mapped
                        }
                    } else {
                        preparedMessages = .single(mapped)
                    }
                } else {
                    preparedMessages = .single(mapped)
                }
                return observe(preparedMessages |> mapToSignal { messages in
                    return enqueueMessages(account: context.account, peerId: peerId, messages: messages)
                } |> mapToSignal { value in
                    let emojis = emojiText.recentEmojiCandidates
                    var saves: [Signal<Void, NoError>] = []
                    if !emojis.isEmpty {
                        saves.append(saveUsedEmoji(emojis, postbox: context.account.postbox))
                    }
                    if !inlineMedia.isEmpty {
                        saves.append(saveAnimatedUsedEmoji(inlineMedia, postbox: context.account.postbox))
                    }
                    if !saves.isEmpty {
                        return combineLatest(saves) |> map { _ in
                            return value
                        }
                    }
                    return .single(value)
                } |> deliverOnMainQueue)
            } else {
                DispatchQueue.main.async {
                    emptyHandler?()
                }
                return .complete()
            }
        }
        
    }
    
    public static func enqueue(message:EnqueueMessage, context: any AccountContextProtocol, peerId:PeerId) ->Signal<[MessageId?],NoError> {
        return  enqueueMessages(account: context.account, peerId: peerId, messages: [message])
            |> deliverOnMainQueue
    }
    
    public static func generateMedia(for container:MediaSenderContainer, account: Account, isSecretRelated: Bool, isCollage: Bool = false, isUniquelyReferencedTemporaryFile: Bool = true, customPreview: String? = nil, runQueue: Queue? = resourcesQueue, preferredRandomId: Int64? = nil) -> Signal<(Media,String), NoError> {
        let path = container.path
        let prepare = Signal<(VideoFirstFrameGenerator.Outgoing?, CGImage?), NoError> { subscriber in
            let mime = MIMEType(path)
            guard mime.hasPrefix("video"), !(container is VoiceSenderContainer) else {
                subscriber.putNext((nil, nil))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let preview: Signal<VideoFirstFrameGenerator.Outgoing?, NoError>
            if PendingVideoRenders.shared.info(for: path) != nil {
                preview = .single(nil)
            } else {
                preview = VideoFirstFrameGenerator.outgoing(path: path, mimeType: mime)
            }
            let cover: Signal<CGImage?, NoError>
            if !container.isFile, let customPreview, MIMEType(customPreview).hasPrefix("video") {
                cover = VideoFirstFrameGenerator.cover(path: customPreview, maxSize: CGSize(width: 320, height: 320), mimeType: MIMEType(customPreview))
            } else {
                cover = .single(nil)
            }
            return combineLatest(preview, cover).start(next: { result in
                subscriber.putNext(result)
            }, completed: subscriber.putCompletion)
        }
        let input = runQueue.map { queue in prepare |> runOn(queue) |> deliverOn(queue) } ?? prepare
        return input |> map { prepared, cover -> (Media, String) in
            var media: Media?
            let randomId = preferredRandomId ?? arc4random64()

            func fileMedia(_ isMedia: Bool) -> Media {
                let mimeType = resolvedMIMEType(for: container)
                let attrs:[TelegramMediaFileAttribute] = fileAttributes(for:mimeType, path:path, isMedia: isMedia, prepared: prepared)
                let resource: TelegramMediaResource
                if path.isDirectory {
                    resource = LocalFileArchiveMediaResource(randomId: randomId, path: path)
                } else if PendingVideoRenders.shared.info(for: path) != nil {
                    resource = LocalFileVideoMediaResource(randomId: randomId, path: path)
                } else {
                    resource = LocalFileReferenceMediaResource(localFilePath:path,randomId:randomId, size: fileSize(path))
                }
                return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: resource, previewRepresentations: previewForFile(path, frame: prepared?.image, isSecretRelated: isSecretRelated, account: account), videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attrs, alternativeRepresentations: [])
            }
            
            if !container.isFile {
                let mimeType = MIMEType(path)
                if let container = container as? VoiceSenderContainer {
                    let mimeType = voiceMime
                    var attrs:[TelegramMediaFileAttribute] = []
                    let memoryWaveform:Data? = container.data.waveform
                    
                    let resource: TelegramMediaResource
                    if let id = container.id, let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                        resource = LocalFileMediaResource(fileId: id, size: fileSize(path), isSecretRelated: isSecretRelated)
                        account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                    } else {
                        resource = LocalFileReferenceMediaResource(localFilePath:path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile, size: fileSize(path))
                    }
                    
                    attrs.append(.Audio(isVoice: true, duration: Int(container.data.duration), title: nil, performer: nil, waveform: memoryWaveform))
                    media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attrs, alternativeRepresentations: [])
                } else if let container = container as? VideoMessageSenderContainer {
                    var attrs:[TelegramMediaFileAttribute] = []
                    
                    let resource: TelegramMediaResource
                    if let id = container.id, let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                        resource = LocalFileMediaResource(fileId: id, size: fileSize(path), isSecretRelated: isSecretRelated)
                        account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                    } else {
                        resource = LocalFileReferenceMediaResource(localFilePath:path, randomId: randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile, size: fileSize(path))
                    }
                    
                    
                    attrs.append(TelegramMediaFileAttribute.Video(duration: Double(container.duration), size: PixelDimensions(container.size), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil))
                    media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: resource, previewRepresentations: previewForFile(path, frame: prepared?.image, isSecretRelated: isSecretRelated, account: account), videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attrs, alternativeRepresentations: [])

                } else if mimeType.hasPrefix("image/webp") {
                    let resource = LocalFileReferenceMediaResource(localFilePath:path, randomId: randomId, isUniquelyReferencedTemporaryFile: false, size: fileSize(path))
                    
                    media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: resource, previewRepresentations: previewForFile(path, frame: prepared?.image, isSecretRelated: isSecretRelated, account: account), videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: fileAttributes(for: mimeType, path: path, isMedia: true), alternativeRepresentations: [])
                } else if mimeType.hasPrefix("image/") && !mimeType.hasSuffix("gif") {
                    
                    let dimension: CGFloat = FastSettings.photoDimension
                    
                    if let imageData = isolatedImageData(contentsOf: URL(fileURLWithPath: path)), let imageSource = remoteImageSourceCreateWithData(imageData as CFData, nil) {
                        
                        let thumbnailOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: dimension, kCGImageSourceCreateThumbnailFromImageAlways: true]
                        let image = SentPhotoThumbnail.wideGamutImage(data: imageData, maxPixelSize: dimension) ?? remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary)
                        
                        if let image = image {
                           
                            let size = image.size
                            
                            if size.width / 10 > size.height || size.height < 40 {
                                media = fileMedia(true)
                            } else {
                                let data = compressImageToJPEG(image, quality: 0.75)
                                let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).jpeg"
                                FileManager.default.createFile(atPath: path, contents: data)

                                
                                let scaledSize = size.fitted(CGSize(width: dimension, height: dimension))
                                let resource = LocalFileReferenceMediaResource(localFilePath:path,randomId:randomId, isUniquelyReferencedTemporaryFile: isUniquelyReferencedTemporaryFile)
                                
                                media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: randomId), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(scaledSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                            }
                            
                        } else {
                            media = fileMedia(true)
                        }
                    } else {
                       media = fileMedia(true)
                    }
                    
                    
                } else if mimeType.hasPrefix("video"), prepared == nil, PendingVideoRenders.shared.info(for: path) == nil {
                    media = fileMedia(false)
                } else if mimeType.hasPrefix("video") {
                    let attrs:[TelegramMediaFileAttribute] = fileAttributes(for:mimeType, path:path, isMedia: true, inCollage: isCollage, prepared: prepared)
                    
                    let videoCover: TelegramMediaImage?
                    if let customPreview {
                        let representations = previewForFile(customPreview, frame: cover, isSecretRelated: isSecretRelated, account: account, colorQuality: 1.0)
                        videoCover = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                    } else {
                        videoCover = nil
                    }
                    
                    media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: LocalFileVideoMediaResource(randomId: randomId, path: container.path), previewRepresentations: previewForFile(path, frame: prepared?.image, isSecretRelated: isSecretRelated, account: account), videoThumbnails: [], videoCover: videoCover, immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attrs, alternativeRepresentations: [])
                } else if mimeType.hasPrefix("image/gif") {
                    let attrs:[TelegramMediaFileAttribute] = fileAttributes(for:mimeType, path:path, isMedia: true, inCollage: isCollage, prepared: prepared)
                    
                    media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: LocalFileGifMediaResource(randomId: randomId, path: container.path), previewRepresentations: previewForFile(path, frame: prepared?.image, isSecretRelated: isSecretRelated, account: account), videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attrs, alternativeRepresentations: [])
                } else {
                    media = fileMedia(true)
                }
            } else {
                media = fileMedia(false)
            }

            return (media ?? fileMedia(false), container.caption)
        }
    }

    static let maxAnimationFileSize: Int64 = 10 * 1024 * 1024

    static func isAnimatedVideo(hasAudio: Bool, fileSize: Int64?, inCollage: Bool, isEditedPhoto: Bool) -> Bool {
        guard !hasAudio, !inCollage, !isEditedPhoto, let fileSize else {
            return false
        }
        return fileSize < maxAnimationFileSize
    }
    
    public static func fileAttributes(for mime:String, path:String, isMedia:Bool = false, inCollage: Bool = false) -> [TelegramMediaFileAttribute] {
        return fileAttributes(for: mime, path: path, isMedia: isMedia, inCollage: inCollage, prepared: nil)
    }

    private static func fileAttributes(for mime: String, path: String, isMedia: Bool, inCollage: Bool = false, prepared: VideoFirstFrameGenerator.Outgoing?) -> [TelegramMediaFileAttribute] {
        var attrs:[TelegramMediaFileAttribute] = []
        
        if mime.hasPrefix("audio/") {
            //AVURLAsset* asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let tags = audioTags(asset)
            let parts = path.nsstring.lastPathComponent.components(separatedBy: "-")
            let defaultTitle:String
            let defaultPerformer:String
            if let title = tags["title"], let performer = tags["performer"] {
                defaultTitle = title
                defaultPerformer = performer
            } else if parts.count == 2 {
                defaultTitle = parts[0]
                defaultPerformer = parts[1]
            } else {
                defaultTitle = "Untitled"
                defaultPerformer = "Unknown Artist"
            }
            attrs.append(.Audio(isVoice: false, duration: audioFileDuration(asset.duration), title: defaultTitle, performer: defaultPerformer, waveform: nil))
        }
        if mime.hasPrefix("video"), isMedia {
            if let pending = PendingVideoRenders.shared.info(for: path) {
                attrs.append(TelegramMediaFileAttribute.Video(duration: pending.duration, size: PixelDimensions(pending.dimensions), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
                attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent.nsstring.deletingPathExtension.appending(".mp4")))
                if !inCollage, !pending.hasAudio {
                    attrs.append(.Animated)
                }
                return attrs
            }
            let metadata: (size: CGSize, duration: Double, hasAudio: Bool)?
            if let prepared {
                metadata = (prepared.size, prepared.duration, prepared.hasAudio)
            } else {
                let asset = AVURLAsset(url: URL(fileURLWithPath: path))
                if let video = asset.tracks(withMediaType: .video).first {
                    let raw = video.naturalSize.applying(video.preferredTransform)
                    let size = CGSize(width: floor(abs(raw.width)), height: floor(abs(raw.height)))
                    let duration = asset.duration.seconds
                    let valid = size.width >= 1 && size.height >= 1 && size.width <= 65535 && size.height <= 65535 && duration.isFinite && duration > 0
                    metadata = valid ? (size, duration, !asset.tracks(withMediaType: .audio).isEmpty) : nil
                } else {
                    metadata = nil
                }
            }
            if let metadata {
                let isEditedPhoto = EditedPhotoVideos.shared.contains(path: path)
                attrs.append(TelegramMediaFileAttribute.Video(duration: metadata.duration, size: PixelDimensions(metadata.size), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
                attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent.nsstring.deletingPathExtension.appending(".mp4")))
                if isAnimatedVideo(hasAudio: metadata.hasAudio, fileSize: fileSize(path).map { Int64($0) }, inCollage: inCollage, isEditedPhoto: isEditedPhoto) {
                    attrs.append(TelegramMediaFileAttribute.Animated)
                }
                
                if !mime.hasSuffix("mp4") {
                    attrs.append(.hintFileIsLarge)
                }
                return attrs
            }
        }
        
        if mime.hasSuffix("gif"), isMedia {
            let size = isolatedImageData(contentsOf: URL(fileURLWithPath: path)).flatMap {
                ImageDecodeClient.shared.decodeSynchronously($0, options: ImageDecodeOptions(probeOnly: true))?.originalSize
            } ?? .zero
            attrs.append(TelegramMediaFileAttribute.Video(duration: 0, size: size.pixel, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
            if !inCollage {
                attrs.append(TelegramMediaFileAttribute.Animated)
            }
            attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent.nsstring.deletingPathExtension.appending(".mp4")))

        } else if mime.hasPrefix("image"), !mime.hasPrefix("image/webp"),
                  let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)),
                  let decoded = ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(probeOnly: true)) {
            let size = decoded.orientation >= 5 ? NSSize(width: decoded.originalSize.height, height: decoded.originalSize.width) : decoded.originalSize
            attrs.append(TelegramMediaFileAttribute.ImageSize(size: size.pixel))
            attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent))
            
            if mime.hasPrefix("image/webp") {
                attrs.append(.Sticker(displayText: "", packReference: nil, maskData: nil))
            }
        } else if mime.hasPrefix("image/webp") {
            var size: NSSize = NSMakeSize(512, 512)
            if let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)) {
                size = ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(probeOnly: true, format: .webP))?.originalSize ?? size
            }
            
            attrs.append(TelegramMediaFileAttribute.ImageSize(size: size.pixel))
            attrs.append(TelegramMediaFileAttribute.FileName(fileName: path.nsstring.lastPathComponent))
            attrs.append(.Sticker(displayText: "", packReference: nil, maskData: nil))

        } else {
            let getname:(String)->String = { path in
                var result: String = path.nsstring.lastPathComponent
                if result.contains("tg_temp_archive_") {
                    result = "Telegram Archive"
                }
                if path.isDirectory {
                    result += ".zip"
                }
                return result
            }
            attrs.append(TelegramMediaFileAttribute.FileName(fileName: getname(path)))
        }
        return attrs
    }
    
    public static func forwardMessages(messageIds:[MessageId], context: any AccountContextProtocol, peerId:PeerId, replyId: EngineMessageReplySubject?, threadId: Int64?, hideNames: Bool = false, hideCaptions: Bool = false, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, sendPaidMessageStars: StarsAmount? = nil, videoTimestamp: Int32? = nil) -> Signal<[MessageId?], NoError> {
        
        var fwdMessages:[EnqueueMessage] = []
        
        let sorted = messageIds.sorted(by: >)
        
        var attributes: [MessageAttribute] = []        
        if FastSettings.isChannelMessagesMuted(peerId) || silent {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if hideNames || hideCaptions {
            attributes.append(ForwardOptionsMessageAttribute(hideNames: hideNames || hideCaptions, hideCaptions: hideCaptions))
        }
        
        if let sendPaidMessageStars {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
        
        if let date = atDate {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
        }
        if let sendAsPeerId = sendAsPeerId {
            attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
        }
        // Nanogram: forward a video starting from a chosen time (iOS parity).
        if let videoTimestamp {
            attributes.append(ForwardVideoTimestampAttribute(timestamp: videoTimestamp))
        }
        
        let threadId: Int64? = threadId

        for msgId in sorted {
            fwdMessages.append(EnqueueMessage.forward(source: msgId, threadId: threadId, grouping: messageIds.count > 1 ? .auto : .none, attributes: attributes, correlationId: nil))
        }
        return enqueueMessages(account: context.account, peerId: peerId, messages: fwdMessages.reversed())
    }
    
    public static func shareContact(context: any AccountContextProtocol, peerId:PeerId, media:Media, replyId: EngineMessageReplySubject?, threadId: Int64?, sendAsPeerId: PeerId? = nil, sendPaidMessageStars: StarsAmount? = nil) -> Signal<[MessageId?], NoError>  {
        
        var attributes:[MessageAttribute] = []
        if FastSettings.isChannelMessagesMuted(peerId) {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if let sendAsPeerId = sendAsPeerId {
            attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
        }
        
        if let sendPaidMessageStars {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
        return enqueueMessages(account: context.account, peerId: peerId, messages: [EnqueueMessage.message(text: "", attributes: attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
    }
    
    public static func enqueue(media:[MediaSenderContainer], context: any AccountContextProtocol, peerId:PeerId, replyId: EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, silent: Bool = false, atDate:Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId:PeerId? = nil, query: String? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil) ->Signal<[MessageId?], NoError> {
        var senders:[Signal<[MessageId?], NoError>] = []
        
        
       
        
        for path in media {
            
            var attributes:[MessageAttribute] = []
            if FastSettings.isChannelMessagesMuted(peerId) || silent {
                attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
            }
            if let date = atDate {
                attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
            }
            if let sendAsPeerId = sendAsPeerId {
                attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
            }
            if let query = query, !query.isEmpty {
                attributes.append(EmojiSearchQueryMessageAttribute(query: query))
            }
            
            if let sendPaidMessageStars {
                attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
            }
            
            if isSpoiler {
                attributes.append(MediaSpoilerMessageAttribute())
            }
            
            if leadingText {
                attributes.append(InvertMediaMessageAttribute())
            }

            
            if path.isOneTime {
                attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: 0))
            }
            
            if let messageEffect {
                attributes.append(EffectMessageAttribute(id: messageEffect.id))
            }
            
            senders.append(generateMedia(for: path, account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> mapToSignal { media, caption -> Signal< [MessageId?], NoError> in
                let message = EnqueueMessage.message(text: caption, attributes:attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                if let customChatContents  {
                    return customChatContents.enqueueMessages(messages: [message])
                } else {
                    return enqueueMessages(account: context.account, peerId: peerId, messages: [message])
                }
            })
        }
        
        return orderedMediaEnqueue(senders) |> deliverOnMainQueue
    }
    
    public static func enqueue(media:Media, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, collectionId: ItemCollectionId? = nil, customChatContents: ChatCustomContentsProtocol? = nil, sendPaidMessageStars: StarsAmount? = nil) ->Signal<[MessageId?],NoError> {
        return enqueue(media: media, context: context, peerId: peerId, replyId: replyId, threadId: threadId, replyStoryId: replyStoryId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, sendPaidMessageStars: sendPaidMessageStars, observedResult: nil)
    }

    public static func enqueue(media:Media, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, query: String? = nil, collectionId: ItemCollectionId? = nil, customChatContents: ChatCustomContentsProtocol? = nil, sendPaidMessageStars: StarsAmount? = nil, observedResult: ((Int, [MessageId?]) -> Void)?) ->Signal<[MessageId?],NoError> {
        return enqueue(media: [media], caption: ChatTextInputState(), context: context, peerId: peerId, replyId: replyId, threadId: threadId, replyStoryId: replyStoryId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, sendPaidMessageStars: sendPaidMessageStars, observedResult: observedResult)
    }

    public static func canHaveSpoiler(_ media: Media) -> Bool {
        if media is TelegramMediaImage {
            return true
        }
        if let file = media as? TelegramMediaFile {
            return file.isVideo && !file.isInstantVideo && !file.isSticker && !file.isAnimatedSticker
        }
        return false
    }

    public static func enqueue(media:[Media], caption: ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, isCollage: Bool = false, additionText: ChatTextInputState? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, query: String? = nil, collectionId: ItemCollectionId? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, autoremoveTimeout: Int32? = nil, spoilerIndices: Set<Int> = []) ->Signal<[MessageId?],NoError> {
        return enqueue(media: media, caption: caption, context: context, peerId: peerId, replyId: replyId, threadId: threadId, replyStoryId: replyStoryId, isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: sendAsPeerId, query: query, collectionId: collectionId, isSpoiler: isSpoiler, customChatContents: customChatContents, messageEffect: messageEffect, leadingText: leadingText, sendPaidMessageStars: sendPaidMessageStars, suggestPost: suggestPost, autoremoveTimeout: autoremoveTimeout, spoilerIndices: spoilerIndices, observedResult: nil)
    }

    public static func enqueue(media:[Media], caption: ChatTextInputState, context: any AccountContextProtocol, peerId:PeerId, replyId:EngineMessageReplySubject?, threadId: Int64?, replyStoryId: StoryId? = nil, isCollage: Bool = false, additionText: ChatTextInputState? = nil, silent: Bool = false, atDate: Date? = nil, repeatPeriod: Int32? = nil, sendAsPeerId: PeerId? = nil, query: String? = nil, collectionId: ItemCollectionId? = nil, isSpoiler: Bool = false, customChatContents: ChatCustomContentsProtocol? = nil, messageEffect: AvailableMessageEffects.MessageEffect? = nil, leadingText: Bool = false, sendPaidMessageStars: StarsAmount? = nil, suggestPost: ChatInterfaceState.ChannelSuggestPost? = nil, autoremoveTimeout: Int32? = nil, spoilerIndices: Set<Int> = [], observedResult: ((Int, [MessageId?]) -> Void)?) ->Signal<[MessageId?],NoError> {
        
        let dynamicEmojiOrder: Bool = context.stickerSettings.dynamicPackOrder
        
        let parsingUrlType: ParsingType
        if peerId.namespace != Namespaces.Peer.SecretChat {
            parsingUrlType = [.Hashtags]
        } else {
            parsingUrlType = [.Links, .Hashtags]
        }
        
        var attributes:[MessageAttribute] = [TextEntitiesMessageAttribute(entities: caption.messageTextEntities(parsingUrlType, extractDates: peerId.namespace == Namespaces.Peer.CloudUser))]
        let caption = Atomic(value: caption)
        if FastSettings.isChannelMessagesMuted(peerId) || silent {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if let date = atDate {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
        }
        if let sendAsPeerId = sendAsPeerId {
            attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
        }
        if let query = query, !query.isEmpty {
            attributes.append(EmojiSearchQueryMessageAttribute(query: query))
        }
        if let sendPaidMessageStars {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
        if isSpoiler {
            attributes.append(MediaSpoilerMessageAttribute())
        }
        if let messageEffect {
            attributes.append(EffectMessageAttribute(id: messageEffect.id))
        }
        if let attr = suggestPost?.attribute {
            attributes.append(attr)
        }
        if leadingText {
            attributes.append(InvertMediaMessageAttribute())
        }
        // Nanogram: view-once / self-destruct timer for photos and videos (iOS parity)
        if let autoremoveTimeout {
            // countdownBeginTime must stay nil until the recipient opens it; a value here makes the local copy expire at once.
            attributes.append(AutoremoveTimeoutMessageAttribute(timeout: autoremoveTimeout, countdownBeginTime: nil))
        }
                
        let localGroupingKey = isCollage ? arc4random64() : nil
        
        var upCollections:[ItemCollectionId] = []
        if let collectionId = collectionId, dynamicEmojiOrder {
            upCollections.append(collectionId)
        }
        
        var messages: [EnqueueMessage] = []
        let count = media.count
        let inlineMdeia = caption.with { $0.inlineMedia }
        for (i, media) in media.enumerated() {
            let text: String
            if media.isInteractiveMedia {
                text = caption.swap(.init()).inputText
            } else if i == count - 1 {
                text =  caption.swap(.init()).inputText
            } else {
                text = ""
            }
            var messageAttributes = attributes
            if !isSpoiler, spoilerIndices.contains(i), canHaveSpoiler(media) {
                messageAttributes.append(MediaSpoilerMessageAttribute())
            }
            messages.append(EnqueueMessage.message(text: text, attributes: messageAttributes, inlineStickers: inlineMdeia, mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: replyStoryId, localGroupingKey: localGroupingKey, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? upCollections : []))
        }
        
        if let input = additionText {
            var inset:Int = 0
            var input:ChatTextInputState = input
            
            if input.attributes.isEmpty {
                input = ChatTextInputState(inputText: input.inputText.trimmed)
            }
            let mapped = cut_long_message( input.inputText, 4096).map { message -> EnqueueMessage in
                let subState = input.subInputState(from: NSMakeRange(inset, message.length))
                inset += message.length

                var attributes:[MessageAttribute] = [TextEntitiesMessageAttribute(entities: subState.messageTextEntities(parsingUrlType, extractDates: peerId.namespace == Namespaces.Peer.CloudUser))]

                if FastSettings.isChannelMessagesMuted(peerId) || silent {
                    attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
                }
                if let date = atDate {
                    attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod))
                }
                if let sendAsPeerId = sendAsPeerId {
                    attributes.append(SendAsMessageAttribute(peerId: sendAsPeerId))
                }
                if let sendPaidMessageStars {
                    attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
                }
                
                return EnqueueMessage.message(text: subState.inputText, attributes: attributes, inlineStickers: subState.inlineMedia, mediaReference: nil, threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: dynamicEmojiOrder ? subState.upstairCollections : [])
            }
            messages.insert(contentsOf: mapped, at: 0)
        }
        let expectedCount = messages.count
        let signal: Signal<[MessageId?], NoError>
        if let customChatContents {
            signal = customChatContents.enqueueMessages(messages: messages)
        } else {
            signal = enqueueMessages(account: context.account, peerId: peerId, messages: messages)
        }
        return signal |> deliverOnMainQueue |> take(1) |> map { ids in
            observedResult?(expectedCount, ids)
            return ids
        }
    }
    
    
}
