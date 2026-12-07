import Cocoa
import SwiftSignalKit

public typealias PerformanceSignposts = NanogramSignposts

public extension NanogramSignposts.OneShot {
    func endAfterNextCommit() {
        DispatchQueue.main.async {
            CATransaction.setCompletionBlock {
                self.end()
            }
        }
    }
}

public enum LaunchUsableSignpost {
    nonisolated(unsafe) private static let current = Atomic<NanogramSignposts.OneShot?>(value: nil)

    public static func begin() {
        current.swap(NanogramSignposts.OneShot(PerformanceSignpostName.launchToChatListUsable))?.end()
    }

    public static func endAfterNextCommit() {
        current.swap(nil)?.endAfterNextCommit()
    }
}
