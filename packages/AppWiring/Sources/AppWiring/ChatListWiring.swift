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

extension LoomLibraries {
    func connectCommunity() {
        func action(_ name: String, _ body: @escaping (CommunityDialogs, [Value], LoomCall) -> Void) {
            implementAction(name) { args, call in if let dialogs: CommunityDialogs = call.host() { body(dialogs, args, call) } }
        }
        func chatAction(_ name: String, _ body: @escaping (CommunityDialogs, PeerId, [Value], LoomCall) -> Void) {
            action(name) { dialogs, args, call in
                if let id = args.first.flatMap({ Int64($0.text) }), (0..<(1 << 59)).contains(id) { body(dialogs, PeerId(id), args, call) }
            }
        }
        action("navigate.communityRequests") { dialogs, _, _ in dialogs.openRequests() }
        action("navigate.editCommunity") { dialogs, _, _ in dialogs.edit() }
        action("ui.pickCommunityChat") { dialogs, args, call in dialogs.pick(args[0].text, call) }
        chatAction("navigate.addCommunityChat") { dialogs, id, _, _ in dialogs.add(id) }
        chatAction("navigate.communityForum") { _, id, _, call in
            if let context = AppCall.account(call) { ForumUI.open(id, addition: false, context: context, fullWidth: true) }
        }
        chatAction("navigate.communityChat") { dialogs, id, args, _ in
            var message: MessageId?
            if args.count >= 3, let number = Int32(args[1].text), let namespace = Int32(args[2].text) { message = MessageId(peerId: id, namespace: namespace, id: number) }
            dialogs.open(id, message: message, thread: args.count == 4 ? Int64(args[3].text) : nil)
        }
        action("navigate.taggedMessages") { dialogs, args, _ in dialogs.showTagged(args[0].text, mine: args[1].isTruthy) }
        chatAction("ui.communityChatMenu") { dialogs, id, _, call in dialogs.menu(id, search: false, call: call) }
        chatAction("ui.communitySearchMenu") { dialogs, id, _, call in dialogs.menu(id, search: true, call: call) }
        action("ui.rowMenuPick") { dialogs, args, _ in dialogs.select(args[0], hover: false) }
        action("ui.rowMenuHover") { dialogs, args, _ in dialogs.select(args[0], hover: true) }
    }
}
