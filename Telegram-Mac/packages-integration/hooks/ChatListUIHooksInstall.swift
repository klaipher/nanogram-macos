import TelegramMediaUtils
import Cocoa
import Localization
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatListUI
import ForumSettingsUI
import SidebarUI
import NanogramLogExport
import ChatUI
import GalleryUI
import PreviewSenderUI
import TelegramContext

extension FWDNavigationAction: @retroactive ChatListForwardAction {

}

extension PeerInfoController: @retroactive ChatListPeerInfoController {

}

extension ChatController: @retroactive ChatListChatController {

}

private func crashReportIcon() -> CGImage? {
    var rect = NSMakeRect(0, 0, 60, 60)
    return NSApp.applicationIconImage?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}

func mapChatListInAppLink(_ link: inAppLink) -> ChatListInAppLink {
    switch link {
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
    default:
        return .other
    }
}

func makeChatListCrashReportCard(_ context: any AccountContextProtocol) -> Signal<ChatListCrashReportCard?, NoError> {
    return nanogramCrashReportStore.reports |> deliverOnMainQueue |> map { reports -> ChatListCrashReportCard? in
        guard let newest = reports.first else {
            return nil
        }
        let title = reports.count == 1 ? L.crashReport.cardTitle : L.crashReport.cardTitleTimes(reports.count)
        return ChatListCrashReportCard(id: newest.incidentId, title: title, info: L.crashReport.cardInfo, icon: crashReportIcon(), action: {
            NanogramLogExport.present(kind: .fullReport, window: context.concrete.window, onDelivered: {
                nanogramCrashReportStore.markHandled(reports)
            })
        }, dismiss: {
            nanogramCrashReportStore.markHandled(reports)
        })
    }
}

func installChatListUIHooks() {
    var hooks = ChatListUIHooks(appPasslock: {
        return (NSApp.delegate as? AppDelegate)?.passlock
    }, externalContext: { peerId, accountId in
        return appDelegate?.supportAccountContextValue?.getExternalContext(peerId: peerId, accountId: accountId)
    }, chatListFilterId: { filter in
        return filter.id
    })
    hooks.showRecentDownloadedGallery = { context, message, interaction in
        showChatGallery(context: context, message: message, interaction, nil, type: .recentDownloaded, chatMode: nil, chatLocation: nil)
    }
    hooks.showQuickLookPreview = { context, media, stableId, interaction in
        QuickLookPreview.current.show(context: context, with: media, stableId: stableId, interaction)
    }
    ChatListUIHooks.install(hooks)
    AppActions.register(.forumRandomTopicColor) { _, _ in
        return ForumUI.randomTopicColor()
    }
    AppActions.register(.forumMakeIconFile) { _, input in
        return ForumUI.makeIconFile(title: input.0, iconColor: input.1, isGeneral: input.2)
    }
    AppActions.register(.forumOpenTopic) { context, input in
        return ForumUI.openTopic(input.0, peerId: input.1, context: context)
    }
}
