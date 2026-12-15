import AppKit
import Postbox
import TelegramCore

public struct NotificationListenerHooks {
    let isKeyWindow: (AccountRecordId) -> Bool?
    let deliver: (NSUserNotification) -> Void
    /// Nanogram (Focus filter): the chat's details for the Focus check, read inside the notification transaction.
    /// Returns nil when no Focus filter needs them. The value is opaque here and is handed back to `allowsDelivery`.
    let focusChat: (_ transaction: Transaction, _ accountId: Int64, _ peerId: PeerId, _ isMuted: Bool, _ hasUnseenMention: Bool) -> Any?
    /// Nanogram (Focus filter): false when the active Focus filter silences this chat.
    let allowsDelivery: (_ accountId: Int64, _ chat: Any?, _ peerId: PeerId) -> Bool
    /// Nanogram (communication notifications): the userInfo keys that make the notification a communication
    /// notification (conversation, sender, group, thread, muted and account).
    let communicationInfo: (_ message: Message, _ accountId: Int64) -> [String: Any]

    private static var installed: Self?

    static var shared: Self {
        guard let installed else {
            preconditionFailure("Install notification listener hooks before creating a listener")
        }
        return installed
    }

    public init(
        isKeyWindow: @escaping (AccountRecordId) -> Bool?,
        deliver: @escaping (NSUserNotification) -> Void,
        focusChat: @escaping (_ transaction: Transaction, _ accountId: Int64, _ peerId: PeerId, _ isMuted: Bool, _ hasUnseenMention: Bool) -> Any? = { _, _, _, _, _ in nil },
        allowsDelivery: @escaping (_ accountId: Int64, _ chat: Any?, _ peerId: PeerId) -> Bool = { _, _, _ in true },
        communicationInfo: @escaping (_ message: Message, _ accountId: Int64) -> [String: Any] = { _, _ in [:] }
    ) {
        self.isKeyWindow = isKeyWindow
        self.deliver = deliver
        self.focusChat = focusChat
        self.allowsDelivery = allowsDelivery
        self.communicationInfo = communicationInfo
    }

    public static func install(_ hooks: Self) {
        installed = hooks
    }
}
