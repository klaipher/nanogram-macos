import Foundation
import UserNotifications
import SwiftSignalKit
import TelegramCore
import Postbox
import TGUIKit
import ApiCredentials
import AppKit
import NanogramRuntime
import AIAssistantUI
import ChatUI



class UNUserNotifications : NSObject {
    
    enum AuthorizationStatus : Int {
        case notDetermined = 0
        case denied = 1
        case authorized = 2
        case provisional = 3
    }
    fileprivate let manager: SharedNotificationManager
    fileprivate let queue:Queue = Queue(name: "org.telegram.notifies")
    internal required init(manager: SharedNotificationManager) {
        self.manager = manager
        super.init()
        
        registerCategories()
    }
    
    fileprivate var bindings: SharedNotificationBindings {
        return manager.bindings
    }
    
    
    func registerCategories() {
       
    }
    static var _current:UNUserNotifications?
    static func initialize(manager: SharedNotificationManager) {
        _current = UNUserNotificationsNew(manager: manager)
    }
    static var current:UNUserNotifications? {
        return _current
    }
    
    static func recurrentAuthorizationStatus(_ context: AccountContext) -> Signal<AuthorizationStatus, NoError> {
        let requery = context.window.keyWindowUpdater |> mapToSignal { isKey -> Signal<AuthorizationStatus, NoError> in
            return isKey ? authorizationStatus : .complete()
        }
        return (authorizationStatus |> then(requery)) |> distinctUntilChanged
    }
    
    static var authorizationStatus: Signal<AuthorizationStatus, NoError> {
        return Signal { subscriber in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                if let value = AuthorizationStatus(rawValue: settings.authorizationStatus.rawValue) {
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                }
            }
            return EmptyDisposable
        }
    }
    
    fileprivate func activateNotification(userInfo:[AnyHashable : Any], replyText: String? = nil) {
        if manager.deferUntilPasscodeUnlock({ [weak self] in self?.activateNotification(userInfo: userInfo) }) {
            manager.find(nil)?.window.makeKeyAndOrderFront(nil)
            activateApp()
            return
        }
        if let conversation = userInfo["ai.conversation"] as? Int, let accountId = userInfo["accountId"] as? Int64 {
            activateApp()
            _ = AIAssistantChats.activateNotification(account: accountId, conversation: Int32(conversation))
            return
        }
        if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32, let accountId = userInfo["accountId"] as? Int64 {
            guard let account = manager.activeAccounts.accounts.first(where: { $0.0 == AccountRecordId(rawValue: accountId) })?.1 else {
                return
            }
            let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
            self.bindings.navigateToStory(account, peerId)
            return
        }
        if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply"), let accountId = userInfo["accountId"] as? Int64 {
            
            let accountId = AccountRecordId(rawValue: accountId)
            
            guard let account = manager.activeAccounts.accounts.first(where: {$0.0 == accountId})?.1 else {
                return
            }
            
            closeAllModals()
            
            if let text = replyText {
                let reply: (PeerId, MessageId?) -> Void = { peerId, replyToMessageId in
                    let enqueue: (String) -> Void = { text in
                        _ = enqueueMessages(account: account, peerId: peerId, messages: [EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: Int64(messageId.id), replyToMessageId: replyToMessageId.flatMap { .init(messageId: $0, quote: nil, innerSubject: nil) }, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
                        ChatAgentHooks.shared.observe?(peerId, "", .messageSent(text: text))
                    }
                    if let rewrite = ChatAgentHooks.shared.transform?(peerId, .send, text) {
                        _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { enqueue($0) })
                    } else {
                        enqueue(text)
                    }
                }
                if let sourceMessageId = getNotificationMessageId(userInfo: userInfo, for: "source") {
                    var replyToMessageId:MessageId?
                    if sourceMessageId.peerId.namespace != Namespaces.Peer.CloudUser {
                        replyToMessageId = sourceMessageId
                    }
                    reply(sourceMessageId.peerId, replyToMessageId)
                } else {
                    var replyToMessageId:MessageId?
                    if messageId.peerId.namespace != Namespaces.Peer.CloudUser {
                        replyToMessageId = messageId
                    }
                    reply(messageId.peerId, replyToMessageId)
                }
            } else {
                let fromId = getNotificationMessageId(userInfo: userInfo, for: "source")
                let threadData: MessageHistoryThreadData?
                if let data = userInfo["thread_data"] as? Data {
                    threadData = CodableEntry(data: data).get(MessageHistoryThreadData.self)
                } else {
                    threadData = nil
                }
                let isThread = userInfo["is_thread"] as? Bool
                if let threadId = getNotificationMessageId(userInfo: userInfo, for: "thread"), isThread == true {
                    self.bindings.navigateToThread(account, threadId, fromId, threadData)
                } else {
                    self.bindings.navigateToChat(account, messageId.peerId)
                }
                
                manager.find(accountId)?.window.makeKeyAndOrderFront(nil)
                activateApp()
            }
        } else {
            manager.find(nil)?.window.makeKeyAndOrderFront(nil)
            activateApp()
        }
    }
    
    func add(_ notification: NSUserNotification) -> Void {
        
    }
    
    var isLockedForCalls: Bool {
        return manager.isLocked
    }
    
    func postIncomingCall(_ info: IncomingCallNotificationInfo, title: String, body: String) {
        
    }
    
    func removeIncomingCall(callId: String) {
        
    }
    
    func clearNotifies(_ peerId:PeerId, maxId:MessageId) {
        
    }


    func clearNotifies(by msgIds: [MessageId]) {
       
    }

    func clearNotifies(peerIds: Set<PeerId>) {

    }

    static func notificationPeerId(_ userInfo: [AnyHashable: Any]) -> PeerId? {
        if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
            return messageId.peerId
        }
        if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 {
            return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
        }
        return nil
    }
    
    func authorize(completion:@escaping(UNUserNotifications)->Void) {
        
    }

}


final class UNUserNotificationsNew : UNUserNotifications, UNUserNotificationCenterDelegate {
    
    private var soundSettings: UNNotificationSetting? = nil
    required init(manager: SharedNotificationManager) {
        super.init(manager: manager)
        UNUserNotificationCenter.current().delegate = self
    }
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {

        completionHandler([.alert, .sound])
    }
    
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    
        let callUserInfo = response.notification.request.content.userInfo
        if IncomingCallNotification.isCall(userInfo: callUserInfo) {
            if response.actionIdentifier != UNNotificationDismissActionIdentifier, let target = IncomingCallNotification.target(actionIdentifier: response.actionIdentifier, userInfo: callUserInfo) {
                IncomingCallPresenter.shared.respond(to: target)
            }
            completionHandler()
            return
        }
        
        switch response.actionIdentifier {
        case UNNotificationDismissActionIdentifier: // Notification was dismissed by user
            completionHandler()
        case UNNotificationDefaultActionIdentifier:
            activateNotification(userInfo: response.notification.request.content.userInfo)
            if manager.requestUserAttention {
                NSApp.requestUserAttention(.informationalRequest)
            }
            completionHandler()
         case UNNotification.replyCategory:
            if let textResponse = response as? UNTextInputNotificationResponse {
                let reply = textResponse.userText
                activateNotification(userInfo: response.notification.request.content.userInfo, replyText: reply)
                completionHandler()
            }
        default:
            completionHandler()
        }
    }
    
    override func registerCategories() {
        let replyAction = UNTextInputNotificationAction(identifier: "reply", title: strings().notificationReply, options: [], textInputButtonTitle: strings().notificationTitleReply, textInputPlaceholder: strings().notificationInputReply)
        
        
        let replyCategory = UNNotificationCategory(identifier: "reply", actions: [replyAction], intentIdentifiers: [], options: [])
        let callCategory = IncomingCallNotification.makeCategory(acceptTitle: strings().callAccept, declineTitle: strings().callDecline)
        UNUserNotificationCenter.current().setNotificationCategories([replyCategory, callCategory])
        
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            self?.soundSettings = settings.soundSetting
        }
    }
    override func add(_ notification: NSUserNotification) -> Void {
        let content = UNMutableNotificationContent()
        content.title = notification.title ?? ""
        content.body = notification.informativeText ?? ""
        content.subtitle = notification.subtitle ?? ""
        
        if notification.hasReplyButton {
            content.categoryIdentifier = UNNotification.replyCategory
        }
        
        let avatarPNG = notification.contentImage.flatMap { $0.nanogramPNGRepresentation }
        if let avatarPNG = avatarPNG, let attachment = UNNotificationAttachment.create(identifier: notification.identifier ?? "image", png: avatarPNG) {
            content.attachments = [attachment]
        }
        content.userInfo = notification.userInfo ?? [:]
        let soundSettings = self.soundSettings
        
        guard let containerUrl = ApiEnvironment.legacyContainerURL?.path else {
            return
        }
        
        if let soundName = notification.soundName {
            if soundName == "default" {
                content.sound = .default
            } else {
                if let soundSettings = soundSettings {
                    switch soundSettings {
                    case .enabled:
                        if soundName.hasPrefix(containerUrl) {
                            content.sound = nil
                            appDelegate?.playSound(soundName)
                        } else {
                            let name = soundName.nsstring.lastPathComponent.nsstring.deletingPathExtension
                            content.sound = .init(named: .init(name))
                        }
                    default:
                        break
                    }
                }
            }
        }
        
        var finalContent: UNNotificationContent = content
        if let info = CommunicationNotificationInfo(userInfo: content.userInfo, avatarPNG: avatarPNG) {
            finalContent = CommunicationNotifications.apply(info, to: content)
        }

        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notification.identifier ?? "", content: finalContent, trigger: nil), withCompletionHandler: { error in
                        
           
        })
    }
    
    override func postIncomingCall(_ info: IncomingCallNotificationInfo, title: String, body: String) {
        let request = IncomingCallNotification.makeRequest(info, title: title, body: body)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: { error in
            CallDiagnostics.log("ring: notification for call \(info.callId) \(error == nil ? "posted" : "failed")")
        })
    }
    
    override func removeIncomingCall(callId: String) {
        let identifiers = IncomingCallNotification.removalIdentifiers(callId: callId)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }
    
    override func authorize(completion: @escaping (UNUserNotifications) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound], completionHandler: { [weak self] completed, error in
            if completed, let strongSelf = self {
                completion(strongSelf)
            }
        })
    }
    
    private var deliveredClearer: DeliveredNotificationClearer<MessageId> {
        return DeliveredNotificationClearer(center: UNUserNotificationCenter.current(), key: { userInfo in
            return getNotificationMessageId(userInfo: userInfo, for: "reply")
        })
    }

    override func clearNotifies(_ peerId:PeerId, maxId:MessageId) {
        let clearer = self.deliveredClearer
        queue.async {
            let now = Int32(Date().timeIntervalSince1970)
            clearer.remove(where: { notificationMessageId, userInfo in
                let timestamp = userInfo["timestamp"] as? Int32 ?? 0
                if notificationMessageId.peerId == peerId, notificationMessageId <= maxId {
                    return true
                }
                return timestamp == 0 || Int64(timestamp) + 24 * 60 * 60 < Int64(now)
            })
        }
    }


    override func clearNotifies(peerIds: Set<PeerId>) {
        guard !peerIds.isEmpty else {
            return
        }
        queue.async {
            let manager = UNUserNotificationCenter.current()
            manager.getDeliveredNotifications(completionHandler: { notifications in
                let identifiers = notifications.filter { notification in
                    return UNUserNotifications.notificationPeerId(notification.request.content.userInfo).map { peerIds.contains($0) } ?? false
                }.map { $0.request.identifier }
                if !identifiers.isEmpty {
                    manager.removeDeliveredNotifications(withIdentifiers: identifiers)
                }
            })
            manager.getPendingNotificationRequests(completionHandler: { requests in
                let identifiers = requests.filter { request in
                    return UNUserNotifications.notificationPeerId(request.content.userInfo).map { peerIds.contains($0) } ?? false
                }.map { $0.identifier }
                if !identifiers.isEmpty {
                    manager.removePendingNotificationRequests(withIdentifiers: identifiers)
                }
            })
        }
    }

    override func clearNotifies(by msgIds: [MessageId]) {
        let clearer = self.deliveredClearer
        queue.async {
            clearer.remove(matching: Set(msgIds))
        }
    }
}







private extension UNNotificationAttachment {

    static func create(identifier: String, png: Data) -> UNNotificationAttachment? {
        guard let fileURL = NotificationAvatarStore.write(png, identifier: identifier) else {
            return nil
        }
        return try? UNNotificationAttachment(identifier: fileURL.lastPathComponent, url: fileURL, options: nil)
    }
}

private extension NSImage {
    var nanogramPNGRepresentation: Data? {
        guard let cgImage = self.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }
}


private extension UNNotification {
    static let replyCategory: String = "reply"
}
