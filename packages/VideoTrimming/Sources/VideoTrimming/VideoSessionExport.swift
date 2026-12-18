import AVFoundation
import Foundation

private final class PendingVideoExport: @unchecked Sendable {
    struct Work {
        let session: AVAssetExportSession
        let completion: (Bool) -> Void
    }

    private let lock = NSLock()
    private var pending: Work?

    init(session: AVAssetExportSession, completion: @escaping (Bool) -> Void) {
        self.pending = Work(session: session, completion: completion)
    }

    func take() -> Work? {
        self.lock.lock()
        defer { self.lock.unlock() }
        let value = self.pending
        self.pending = nil
        return value
    }
}

public func exportVideoSession(_ session: AVAssetExportSession, to url: URL, as type: AVFileType, completion: @escaping (Bool) -> Void) -> () -> Void {
    let pending = PendingVideoExport(session: session, completion: completion)
    if #available(macOS 10.15, *) {
        let task = Task {
            guard let work = pending.take() else { return }
            do {
                try Task.checkCancellation()
                try await work.session.export(to: url, as: type)
                work.completion(!Task.isCancelled)
            } catch {
                work.completion(false)
            }
        }
        return { task.cancel() }
    } else {
        session.outputURL = url
        session.outputFileType = type
        session.exportAsynchronously {
            guard let work = pending.take() else { return }
            work.completion(work.session.status == .completed)
        }
        return { session.cancelExport() }
    }
}
