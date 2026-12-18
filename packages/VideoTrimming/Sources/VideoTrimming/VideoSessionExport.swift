import AVFoundation
import Foundation

public func exportVideoSession(_ session: AVAssetExportSession, to url: URL, as type: AVFileType, completion: @escaping (Bool) -> Void) -> () -> Void {
    if #available(macOS 10.15, *) {
        let task = Task {
            do {
                try Task.checkCancellation()
                try await session.export(to: url, as: type)
                completion(!Task.isCancelled)
            } catch {
                completion(false)
            }
        }
        return { task.cancel() }
    } else {
        session.outputURL = url
        session.outputFileType = type
        session.exportAsynchronously { completion(session.status == .completed) }
        return { session.cancelExport() }
    }
}
