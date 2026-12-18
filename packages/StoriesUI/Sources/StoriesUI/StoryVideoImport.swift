import AVFoundation
import Foundation

struct StoryVideoImport {
    let frame: CGImage
    let duration: Double
    let startTime: Double
    let location: StoryCreationSourceLocation?

    static func cover(_ seconds: Double) -> CMTime {
        guard seconds.isFinite, seconds > 0 else { return .zero }
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        return time.isNumeric ? time : .zero
    }

    static func start(asset: AVAsset, coverTime: Double, location: StoryCreationSourceLocation?, completion: @escaping (StoryVideoImport?) -> Void) -> () -> Void {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1080, height: 1920)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        let requested = cover(coverTime)
        if #available(macOS 13.0, *) {
            let task = Task {
                let result = try? await read(asset: asset, generator: generator, requested: requested, location: location)
                if !Task.isCancelled { completion(result) }
            }
            return {
                task.cancel()
                generator.cancelAllCGImageGeneration()
            }
        } else {
            let duration = asset.duration.seconds
            guard duration.isFinite, duration > 0 else {
                completion(nil)
                return {}
            }
            var resolved = location
            if resolved == nil {
                formats: for format in asset.availableMetadataFormats {
                    for item in asset.metadata(forFormat: format) where StoryCreationSourceLocation.isVideoLocation(item) {
                        if let value = item.stringValue, let coordinate = StoryCreationSourceLocation(iso6709: value) {
                            resolved = coordinate
                            break formats
                        }
                    }
                }
            }
            let start = asset.tracks(withMediaType: .video).first?.timeRange.start.seconds ?? 0
            let complete: (CGImage?) -> Void = { [resolved] image in
                completion(image.map { StoryVideoImport(frame: $0, duration: duration, startTime: start.isFinite ? start : 0, location: resolved) })
            }
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: requested)]) { _, image, _, status, _ in
                guard status != .cancelled else { return }
                if let image {
                    complete(image)
                } else {
                    generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) { _, fallback, _, status, _ in
                        if status != .cancelled { complete(fallback) }
                    }
                }
            }
            return { generator.cancelAllCGImageGeneration() }
        }
    }

    @available(macOS 13.0, *)
    private static func read(asset: AVAsset, generator: AVAssetImageGenerator, requested: CMTime, location: StoryCreationSourceLocation?) async throws -> StoryVideoImport? {
        try Task.checkCancellation()
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { return nil }
        try Task.checkCancellation()
        let image: CGImage
        do {
            image = try await generator.image(at: requested).image
        } catch {
            try Task.checkCancellation()
            image = try await generator.image(at: .zero).image
        }
        try Task.checkCancellation()
        let track = try? await asset.loadTracks(withMediaType: .video).first
        let start = (try? await track?.load(.timeRange).start.seconds) ?? 0
        var resolved = location
        if resolved == nil {
            try Task.checkCancellation()
            resolved = await StoryCreationSourceLocation.video(asset)
        }
        return StoryVideoImport(frame: image, duration: duration, startTime: start.isFinite ? start : 0, location: resolved)
    }
}
