import TelegramMediaImages
import Foundation
import AVFoundation
import ImageIO
import CoreServices
import SwiftSignalKit

struct EditedAvatarVideoRange {
    let timeRange: CMTimeRange
    let thumbnailTime: CMTime
    let keyFrame: Double?

    init?(duration: Double, leftTrim: Double, rightTrim: Double, keyFrame: Double?) {
        guard duration.isFinite, duration > 0, leftTrim.isFinite, rightTrim.isFinite, leftTrim >= 0, rightTrim <= 1, leftTrim < rightTrim, keyFrame?.isFinite != false else { return nil }
        let start = CMTime(seconds: leftTrim * duration, preferredTimescale: 1000)
        let end = CMTime(seconds: rightTrim * duration, preferredTimescale: 1000)
        guard start.isNumeric, end.isNumeric, end > start else { return nil }
        self.timeRange = CMTimeRange(start: start, end: end)
        let thumbnail = min(max(start.seconds, (keyFrame ?? leftTrim) * duration), max(start.seconds, end.seconds - 0.05))
        guard thumbnail.isFinite else { return nil }
        let thumbnailTime = CMTime(seconds: thumbnail, preferredTimescale: 1000)
        self.thumbnailTime = thumbnailTime
        self.keyFrame = keyFrame.map { _ in max(0, thumbnailTime.seconds - start.seconds) }
    }
}

enum AvatarExportMedia {
    static func progress(_ value: Double) -> Float? {
        guard value.isFinite else { return nil }
        return Float(min(1, max(0, value)))
    }

    static func thumbnail(_ generator: AVAssetImageGenerator, at time: CMTime, completion: @escaping (CGImage?) -> Void) -> () -> Void {
        if #available(macOS 13.0, *) {
            let task = Task {
                guard !Task.isCancelled else { return }
                let image = try? await generator.image(at: time).image
                if !Task.isCancelled { completion(image) }
            }
            return {
                task.cancel()
                generator.cancelAllCGImageGeneration()
            }
        } else {
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, _, status, _ in
                if status != .cancelled { completion(status == .succeeded ? image : nil) }
            }
            return { generator.cancelAllCGImageGeneration() }
        }
    }

    static func write(_ session: AVAssetExportSession, to url: URL, completion: @escaping (Double?) -> Void) -> () -> Void {
        if #available(macOS 12.0, *) {
            let task = Task {
                do {
                    try Task.checkCancellation()
                    try await session.export(to: url, as: .mp4)
                    try Task.checkCancellation()
                    let asset = AVURLAsset(url: url)
                    let duration = try await asset.load(.duration).seconds
                    guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                        completion(nil)
                        return
                    }
                    completion(Task.isCancelled ? nil : duration)
                } catch {
                    completion(nil)
                }
            }
            return { task.cancel() }
        } else {
            session.outputURL = url
            session.outputFileType = .mp4
            session.exportAsynchronously {
                guard session.status == .completed, session.error == nil else {
                    completion(nil)
                    return
                }
                let asset = AVURLAsset(url: url)
                let duration = asset.duration.seconds
                completion(duration.isFinite && duration > 0 && !asset.tracks(withMediaType: .video).isEmpty ? duration : nil)
            }
            return { session.cancelExport() }
        }
    }
}

private final class EditedAvatarVideoFiles {
    let videoPath = NSTemporaryDirectory() + "avatar_\(UUID().uuidString).mp4"
    let thumbnailPath = NSTemporaryDirectory() + "avatar_\(UUID().uuidString).jpg"
    private let transferred = Atomic(value: false)

    func transfer() {
        _ = self.transferred.swap(true)
    }

    func removeUnclaimed() {
        guard !self.transferred.with({ $0 }) else { return }
        try? FileManager.default.removeItem(atPath: self.videoPath)
        try? FileManager.default.removeItem(atPath: self.thumbnailPath)
    }

    deinit {
        self.removeUnclaimed()
    }
}

private final class EditedAvatarVideoExport {
    static let queue = Queue(name: "org.telegram.edited-avatar-export")
    private let cancelled = Atomic(value: false)
    private let files = EditedAvatarVideoFiles()
    private let subscriber: Subscriber<VideoAvatarGeneratorState, NoError>
    private var exportSession: AVAssetExportSession?
    private var cancelPending: (() -> Void)?
    private var cancelProgress: (() -> Void)?
    private var started = false
    private var finished = false

    init(subscriber: Subscriber<VideoAvatarGeneratorState, NoError>) {
        self.subscriber = subscriber
    }

    deinit {
        self.cancelProgress?()
        self.cancelPending?()
        self.files.removeUnclaimed()
    }

    func start(asset: AVComposition, composition: AVVideoComposition, quality: String, range: EditedAvatarVideoRange) {
        guard !self.started, !self.finished else { return }
        self.started = true
        guard !self.cancelled.with({ $0 }), let exportSession = AVAssetExportSession(asset: asset, presetName: quality), exportSession.supportedFileTypes.contains(.mp4) else {
            self.finish(keyFrame: nil, duration: nil)
            return
        }
        self.exportSession = exportSession
        exportSession.shouldOptimizeForNetworkUse = true
        exportSession.videoComposition = composition
        exportSession.timeRange = range.timeRange
        if #available(OSX 10.14, *) {
            exportSession.fileLengthLimit = 2 * 1024 * 1024
        }
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.maximumSize = CGSize(width: 640, height: 640)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.requestedTimeToleranceBefore = .zero
        imageGenerator.requestedTimeToleranceAfter = .zero
        imageGenerator.videoComposition = composition
        self.cancelPending = AvatarExportMedia.thumbnail(imageGenerator, at: range.thumbnailTime) { [weak self] image in
            Self.queue.async {
                self?.writeThumbnail(image, range: range)
            }
        }
    }

    private func writeThumbnail(_ image: CGImage?, range: EditedAvatarVideoRange) {
        guard !self.finished else { return }
        self.cancelPending = nil
        guard !self.cancelled.with({ $0 }), let exportSession = self.exportSession, let image,
              let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: self.files.thumbnailPath) as CFURL, MediaImageTypeID.jpeg, 1, nil) else {
            self.finish(keyFrame: nil, duration: nil)
            return
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.3] as CFDictionary)
        guard CGImageDestinationFinalize(destination), !self.cancelled.with({ $0 }) else {
            self.finish(keyFrame: nil, duration: nil)
            return
        }
        self.subscriber.putNext(.start(thumb: self.files.thumbnailPath))
        guard !self.cancelled.with({ $0 }) else {
            self.finish(keyFrame: nil, duration: nil)
            return
        }
        if #available(macOS 15.0, *) {
            let states = exportSession.states(updateInterval: 0.05)
            let task = Task { [weak self] in
                for await state in states {
                    guard !Task.isCancelled else { return }
                    if case let .exporting(progress) = state {
                        let value = progress.fractionCompleted
                        Self.queue.async { [weak self] in self?.reportProgress(value) }
                    }
                }
            }
            self.cancelProgress = { task.cancel() }
        } else {
            let timer = SwiftSignalKit.Timer(timeout: 0.05, repeat: true, completion: { [weak self] in
                guard let self, let value = self.exportSession?.progress else { return }
                self.reportProgress(Double(value))
            }, queue: Self.queue)
            self.cancelProgress = { timer.invalidate() }
            timer.start()
        }
        let files = self.files
        self.cancelPending = AvatarExportMedia.write(exportSession, to: URL(fileURLWithPath: files.videoPath)) { [weak self, files] duration in
            Self.queue.async {
                guard let self else {
                    files.removeUnclaimed()
                    return
                }
                guard !self.finished else {
                    files.removeUnclaimed()
                    return
                }
                self.cancelPending = nil
                self.finish(keyFrame: range.keyFrame, duration: duration)
            }
        }
    }

    private func reportProgress(_ value: Double) {
        guard !self.finished, !self.cancelled.with({ $0 }), let progress = AvatarExportMedia.progress(value) else { return }
        self.subscriber.putNext(.progress(progress))
    }

    private func finish(keyFrame: Double?, duration: Double?) {
        guard !self.finished else { return }
        self.finished = true
        self.cancelProgress?()
        self.cancelProgress = nil
        self.cancelPending?()
        self.cancelPending = nil
        self.exportSession = nil
        if let duration, !self.cancelled.with({ $0 }) {
            let keyFrame = keyFrame.map { max(0, min($0, duration - 0.05)) }
            self.files.transfer()
            self.subscriber.putNext(.complete(thumb: self.files.thumbnailPath, video: self.files.videoPath, keyFrame: keyFrame))
            self.subscriber.putCompletion()
        } else {
            self.files.removeUnclaimed()
            if !self.cancelled.with({ $0 }) {
                self.subscriber.putNext(.error)
                self.subscriber.putCompletion()
            }
        }
    }

    func cancel() {
        _ = self.cancelled.swap(true)
        Self.queue.async {
            self.finish(keyFrame: nil, duration: nil)
        }
    }
}

func generateEditedAvatarVideo(_ asset: AVComposition, composition: AVVideoComposition, quality: String, leftTrim: Double, rightTrim: Double, keyFrame: Double?) -> Signal<VideoAvatarGeneratorState, NoError> {
    return Signal { subscriber in
        let operation = EditedAvatarVideoExport(subscriber: subscriber)
        EditedAvatarVideoExport.queue.justDispatch {
            guard let range = EditedAvatarVideoRange(duration: asset.duration.seconds, leftTrim: leftTrim, rightTrim: rightTrim, keyFrame: keyFrame) else {
                subscriber.putNext(.error)
                subscriber.putCompletion()
                return
            }
            operation.start(asset: asset, composition: composition, quality: quality, range: range)
        }
        return ActionDisposable {
            operation.cancel()
        }
    }
}
