import Foundation
import Postbox

enum ChatListReadiness {
    static func isReady(isLoading: Bool, hasContent: Bool) -> Bool {
        return hasContent || !isLoading
    }

    static let defaultFallbackDelay: TimeInterval = 1.0
    static let forumFallbackDelay: TimeInterval = 0.35

    static func fallbackDelay(mode: PeerListMode) -> TimeInterval {
        switch mode {
        case .forum, .savedMessagesChats:
            return forumFallbackDelay
        default:
            return defaultFallbackDelay
        }
    }
}

enum ChatListPendingPushPolicy {
    static func cancels(pendingMode: PeerListMode, newLocationPeerId: PeerId?, folderChanged: Bool) -> Bool {
        let pendingPeerId: PeerId
        switch pendingMode {
        case let .forum(peerId, _, _):
            pendingPeerId = peerId
        case let .savedMessagesChats(peerId):
            pendingPeerId = peerId
        default:
            return false
        }
        if folderChanged {
            return true
        }
        guard let newLocationPeerId else {
            return false
        }
        return newLocationPeerId != pendingPeerId
    }
}
