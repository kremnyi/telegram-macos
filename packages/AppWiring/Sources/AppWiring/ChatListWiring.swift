import ChatListUI
import ChatModeTypes
import FoundationUtils
import HiddenChats
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

func binding<T: AnyObject, U>(_ name: String, _ read: @escaping (T) -> U) -> (LoomCall) -> U? { { ($0.host() ?? $0.ownerScreen?.hostObject(name) as T?).map(read) } }

extension LoomAppDataAccountHooks {
    mutating func connectChatList(_ context: any AppAccountContext) {
        let account = context.account
        downloads = binding("downloads") { (source: DownloadResources) in (source.entries, source.query, source.bind, { $0.file }, source.attributes, source.status, source.perform) }
        savedDialogs = {
            let dialogs = chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: account.peerId), location: .Initial(0, nil), filter: nil, account: account)
            return combineLatest(dialogs, HiddenChatsContext.context(for: account).visibility) |> deliverOnPrepareQueue
                |> map { update, visibility in (visibility.apply(to: update.list), visibility.isPrivate, ChatListRowItem.dialogClock) }
        }
        dialogFields = { [weak context] item in
            guard let context else { return [:] }
            return ChatListRowItem.dialogFields(peer: item.renderedPeer.peer?._asPeer(), peerId: item.renderedPeer.peerId, messages: item.messages.map { $0._asMessage() },
                                                renderedPeer: item.renderedPeer, pinned: item.chatListIndex.pinningIndex != nil, muted: item.isMuted, context: context)
        }
    }
}
