import Foundation
import AVFoundation

struct EditedAvatarVideoGeometry {
    let size: CGSize
    let transform: CGAffineTransform

    init?(naturalSize: CGSize, transform: CGAffineTransform) {
        guard naturalSize.width.isFinite, naturalSize.height.isFinite, naturalSize.width > 0, naturalSize.height > 0, [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy({ $0.isFinite }) else { return nil }
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        guard bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard determinant.isFinite, determinant != 0 else { return nil }
        self.size = bounds.size
        self.transform = transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
    }

    func cropped(selection: CGRect, viewSize: CGSize) -> EditedAvatarVideoGeometry? {
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0, selection.origin.x.isFinite, selection.origin.y.isFinite, selection.width.isFinite, selection.height.isFinite, selection.width > 0, selection.height > 0 else { return nil }
        let scaleX = self.size.width / viewSize.width
        let scaleY = self.size.height / viewSize.height
        let rect = CGRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        let bounded = rect.intersection(CGRect(origin: .zero, size: self.size))
        guard !bounded.isNull, bounded.width > 0, bounded.height > 0 else { return nil }
        let side = min(bounded.width, bounded.height)
        let outputSide = max(16, floor(side / 16) * 16)
        let scale = outputSide / side
        let transform = self.transform.concatenating(CGAffineTransform(translationX: -bounded.minX, y: -bounded.minY)).concatenating(CGAffineTransform(scaleX: scale, y: scale))
        guard scale.isFinite, [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy({ $0.isFinite }) else { return nil }
        return EditedAvatarVideoGeometry(size: CGSize(width: outputSide, height: outputSide), transform: transform)
    }

    private init(size: CGSize, transform: CGAffineTransform) {
        self.size = size
        self.transform = transform
    }
}

func editedAvatarVideoComposition(track: AVCompositionTrack, geometry source: EditedAvatarVideoGeometry, duration: CMTime, selection: CGRect? = nil, viewSize: CGSize? = nil) -> AVVideoComposition? {
    guard duration.isNumeric, duration > .zero else { return nil }
    var geometry = source
    if let selection {
        guard let viewSize, let cropped = source.cropped(selection: selection, viewSize: viewSize) else { return nil }
        geometry = cropped
    }
    let range = CMTimeRange(start: .zero, duration: duration)
    let frameDuration = CMTime(value: 1, timescale: 30)
    if #available(macOS 26.0, *) {
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(geometry.transform, at: .zero)
        let instruction = AVVideoCompositionInstruction(configuration: .init(
            layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)], timeRange: range))
        return AVVideoComposition(configuration: .init(frameDuration: frameDuration, instructions: [instruction], renderSize: geometry.size))
    } else {
        let composition = AVMutableVideoComposition()
        composition.renderSize = geometry.size
        composition.frameDuration = frameDuration
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(geometry.transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = range
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }
}

struct PreparedAvatarVideo {
    let composition: AVComposition
    let track: AVCompositionTrack
    let geometry: EditedAvatarVideoGeometry

    init?(source: AVAssetTrack, duration: CMTime, naturalSize: CGSize, transform: CGAffineTransform) {
        guard duration.isNumeric, duration > .zero,
              let geometry = EditedAvatarVideoGeometry(naturalSize: naturalSize, transform: transform) else { return nil }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        do {
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: .zero)
        } catch {
            return nil
        }
        track.preferredTransform = transform
        self.composition = composition
        self.track = track
        self.geometry = geometry
    }

    @available(macOS 12.0, *)
    static func load(_ asset: AVAsset) async throws -> PreparedAvatarVideo? {
        try Task.checkCancellation()
        guard let source = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let duration = try await asset.load(.duration)
        let (size, transform) = try await source.load(.naturalSize, .preferredTransform)
        try Task.checkCancellation()
        return PreparedAvatarVideo(source: source, duration: duration, naturalSize: size, transform: transform)
    }

    static func prepare(_ asset: AVAsset, completion: @escaping (PreparedAvatarVideo?) -> Void) -> () -> Void {
        if #available(macOS 12.0, *) {
            let task = Task {
                let result = try? await load(asset)
                if !Task.isCancelled {
                    completion(result)
                }
            }
            return { task.cancel() }
        } else if let source = asset.tracks(withMediaType: .video).first {
            completion(PreparedAvatarVideo(source: source, duration: asset.duration, naturalSize: source.naturalSize, transform: source.preferredTransform))
        } else {
            completion(nil)
        }
        return {}
    }
}
