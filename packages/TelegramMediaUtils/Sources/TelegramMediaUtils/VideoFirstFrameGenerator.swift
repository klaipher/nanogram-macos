import Foundation
import AVFoundation
import CoreGraphics
import Postbox
import SwiftSignalKit
import MediaBoxAsset
import UniformTypeIdentifiers
import LottiePlayer

/// Carries a reference that is only touched through thread-safe entry points, so the task closures
/// below capture nothing but Sendable values.
private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) {
        self.value = value
    }
}

func boundedVideoPreparation<Value>(_ input: Signal<Value?, NoError>, seconds: Double) -> Signal<Value?, NoError> {
    return input
    |> then(.single(nil))
    |> timeout(seconds, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
    |> take(1)
}

public enum VideoFirstFrameGenerator {
    @available(macOS 14.0, *)
    static func makeAsset(path: String, mimeType: String) -> AVURLAsset {
        if MediaBoxContent.isProtected(path: path) {
            return mediaBoxAsset(path: path, pathExtension: UTType(mimeType: mimeType)?.preferredFilenameExtension ?? "mp4", mimeType: mimeType)
        }
        return AVURLAsset(url: URL(fileURLWithPath: path), options: [AVURLAssetOverrideMIMETypeKey: mimeType])
    }

    @available(macOS 14.0, *)
    public static func firstFrame(path: String, maxSize: CGSize, mimeType: String) async -> CGImage? {
        return await image(asset: makeAsset(path: path, mimeType: mimeType), maxSize: maxSize)
    }

    @available(macOS 14.0, *)
    private static func image(asset: AVURLAsset, maxSize: CGSize) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = maxSize
        generator.appliesPreferredTrackTransform = true
        let box = UncheckedSendableBox(generator)
        return await withTaskCancellationHandler {
            return try? await box.value.image(at: .zero).image
        } onCancel: {
            box.value.cancelAllCGImageGeneration()
        }
    }

    public struct Outgoing {
        public let image: CGImage?
        public let size: CGSize
        public let duration: Double
        public let hasAudio: Bool
    }

    @available(macOS 14.0, *)
    private static func prepare(_ asset: AVURLAsset) async -> Outgoing? {
        do {
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let (naturalSize, transform) = try await video.load(.naturalSize, .preferredTransform)
            let oriented = naturalSize.applying(transform)
            let size = CGSize(width: floor(abs(oriented.width)), height: floor(abs(oriented.height)))
            let duration = try await asset.load(.duration).seconds
            guard size.width >= 1, size.height >= 1, size.width <= 65535, size.height <= 65535,
                  duration.isFinite, duration > 0 else { return nil }
            let audio = try await asset.loadTracks(withMediaType: .audio)
            return Outgoing(image: nil, size: size, duration: duration, hasAudio: !audio.isEmpty)
        } catch {
            return nil
        }
    }

    public static func outgoing(path: String, mimeType: String) -> Signal<Outgoing?, NoError> {
        guard #available(macOS 14.0, *) else { return .single(nil) }
        return Signal { subscriber in
            let asset = UncheckedSendableBox(makeAsset(path: path, mimeType: mimeType))
            let metadata = request { await prepare(asset.value) }
            let result = boundedVideoPreparation(metadata, seconds: 12)
            |> mapToSignal { info -> Signal<Outgoing?, NoError> in
                guard let info else { return .single(nil) }
                let frame = request { await image(asset: asset.value, maxSize: CGSize(width: 320, height: 320)) }
                return boundedVideoPreparation(frame, seconds: 2)
                |> map { value in
                    Outgoing(image: value, size: info.size, duration: info.duration, hasAudio: info.hasAudio)
                }
            }
            return result.start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }
    }

    public static func cover(path: String, maxSize: CGSize, mimeType: String) -> Signal<CGImage?, NoError> {
        return boundedVideoPreparation(signal(path: path, maxSize: maxSize, mimeType: mimeType), seconds: 2)
    }

    public static func signal(path: String, maxSize: CGSize, mimeType: String) -> Signal<CGImage?, NoError> {
        guard #available(macOS 14.0, *) else {
            return isolatedMediaThumbnail(path: path, maximumSize: maxSize)
        }
        return request { await firstFrame(path: path, maxSize: maxSize, mimeType: mimeType) }
    }

    @available(macOS 14.0, *)
    private static func request<Value>(_ load: @escaping @Sendable () async -> Value) -> Signal<Value, NoError> {
        return Signal { subscriber in
            let box = UncheckedSendableBox(subscriber)
            let task = Task {
                guard !Task.isCancelled else { return }
                let value = await load()
                if !Task.isCancelled {
                    box.value.putNext(value)
                    box.value.putCompletion()
                }
            }
            return ActionDisposable { task.cancel() }
        }
    }
}
