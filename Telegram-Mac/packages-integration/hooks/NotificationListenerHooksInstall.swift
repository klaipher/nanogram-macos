import ChatAppIntents
import NanogramRuntime
import NotificationsCore
import Postbox
import TelegramCore

func installNotificationListenerHooks() {
    NotificationListenerHooks.install(.init(
        isKeyWindow: { appDelegate?.activeContext(for: $0)?.window.isKeyWindow },
        focusChat: { transaction, accountId, peerId, isMuted, hasUnseenMention in
            guard AppChatFocusFolders.shared.needsChatDetails(accountId: accountId) else {
                return nil
            }
            return AppChatFocusFolders.chat(transaction: transaction, peerId: peerId, isMuted: isMuted, hasUnseenMention: hasUnseenMention)
        },
        allowsDelivery: { accountId, chat, peerId in
            return AppChatFocusFolders.shared.allows(accountId: accountId, chat: chat as? ChatFocusChat, peerId: peerId)
        },
        communicationInfo: { message, accountId in
            guard let chatPeer = message.peers[message.id.peerId] else {
                return [:]
            }
            let sender = message.author ?? chatPeer
            var info: [String: Any] = [:]
            info[CommunicationNotificationInfo.conversationKey] = message.id.peerId.toInt64()
            info[CommunicationNotificationInfo.senderIdKey] = sender.id.toInt64()
            info[CommunicationNotificationInfo.senderNameKey] = sender.displayTitle
            if message.id.peerId.namespace != Namespaces.Peer.CloudUser {
                info[CommunicationNotificationInfo.groupNameKey] = chatPeer.displayTitle
            }
            if let threadId = message.threadId {
                info[CommunicationNotificationInfo.threadKey] = threadId
            }
            info[CommunicationNotificationInfo.mutedKey] = message.muted
            info[CommunicationNotificationInfo.accountKey] = accountId
            return info
        },
        deliver: { notification in
            _ = UNUserNotifications.authorizationStatus.start(next: { status in
                switch status {
                case .authorized:
                    UNUserNotifications.current?.add(notification)
                case .notDetermined:
                    UNUserNotifications.current?.authorize { manager in
                        manager.add(notification)
                    }
                default:
                    break
                }
            })
        }
    ))
}
