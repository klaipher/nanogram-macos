import Postbox
import ChatUI

func chatListMessageCounterThread(peerId: PeerId?, threadId: Int64?, isChatListEntry: Bool, isSavedMessages: Bool) -> MessageCounterThread? {
    guard isChatListEntry, !isSavedMessages, let peerId else {
        return nil
    }
    return MessageCounterThread(peerId: peerId, threadId: threadId)
}

extension ChatListRowItem {
    var messageCounterThread: MessageCounterThread? {
        return chatListMessageCounterThread(peerId: self.peerId, threadId: self.mode.threadId, isChatListEntry: self.chatListIndex != nil, isSavedMessages: self.mode.savedMessages)
    }
}
