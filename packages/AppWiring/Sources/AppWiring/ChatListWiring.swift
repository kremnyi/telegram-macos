import ChatListUI
import ChatModeTypes
import FeatureNavigation
import FoundationUtils
import HiddenChats
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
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
        communityDialogs = binding("communityDialogs") { (d: ChatListUI.CommunityDialogs) in (d.id, d.feed, d.previous, d.cache, d.message, d.peer, { d.admin }, d.remember, { ChatListRowItem.dialogClock }) }
        sharedFolder = binding("sharedFolder") { (scope: SharedFolderBinding) in
            var slug: String?, updates: ChatFolderUpdates?, filter: ChatListFilter?
            switch scope.content {
            case let .join(value, _): slug = value
            case let .joinChats(value, _, current): updates = value; filter = current
            case let .remove(current, _, _), let .sharedLinks(current, _): filter = current
            }
            return (scope.peers, slug, updates, filter, scope.managesLinks, scope.changes.get(), scope.link, scope.change, scope.limits, peerCanBeSharedInFolder)
        }
        folderLink = binding("folderLink") { (link: FolderLinkBinding) in
            (link.id, link.link, link.included, link.exposed, peerCanBeSharedInFolder, { (link.saved, link.deleted) = ($0, $0 == nil) })
        }
        loginWidget = binding("loginWidget") { [weak context] (target: LoginWidgetBinding) in
            let data = target.data
            return (data.subject, data.bot._asPeer(), data.userIdHint, { [weak context] in context?.diceCache.animatedEmojies(for: $0) ?? .single([:]) }, { accounts, event, selected, call in
                guard let view = call.origin as? LoomView else { return }
                let items = accounts.map { account, peer, _ -> ContextMenuItem in
                    let id = String(account.id.int64), item = makeAccountMenuItem(AccountWithInfo(account: account, peer: peer))
                    (item.handler, item.state) = ({ call.send(event, [.string(id)]) }, id == selected ? .on : .off)
                    return item
                }
                view.showMenu(items, event: Platform.current.input.currentEvent.flatMap { $0.hostWindow === view.window && $0.kind == .mouseUp ? $0 : nil })
            })
        }
        createSupergroup = { [weak context] title, call, created in
            guard let context, let screen = call.ownerScreen else { return }
            let nav = context.bindings.rootNavigation(), holder = screen.hostObject("peers.createSupergroup") { MetaDisposable() }
            holder.set((ChatListUI.createSupergroup(with: context, defaultText: title) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { [weak screen, weak nav] id in if let id, let screen, nav?.previousController === screen { created(id) } }))
        }
        discovery = (
            recent: { [weak context] in context?.visibleRecentlyPeerUsed ?? [] },
            avatars: { [weak context] accounts, call in
                guard let context, let avatars = LoomPeerRecords.avatars(call, context) else { return }
                for (other, peer, _) in accounts { avatars.updateAccount(other, peer: peer) }
            },
            icon: ForumUI.makeIconFile
        )
    }
}
