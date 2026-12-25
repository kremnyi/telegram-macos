import AppWiring
import ChatHistoryModel
@testable import ChatListUI
import ChatModeTypes
import FeatureNavigation
import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
@testable import TelegramStart
import TelegramUtils
import ThemeTestSupport
import XCTest

private final class Click: DesktopInputHost {
    let currentEvent: DesktopInputEvent?, mouseLocation = CGPoint(x: 20, y: 20), pressedMouseButtons = 0, idleTime: TimeInterval = 0
    let keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, keyboardSelectionDidChange = Notification.Name("ClickKeyboardSelectionDidChange")

    init(in window: PlatformWindow) { currentEvent = DesktopInputEvent(typeMask: PlatformEventKind.mouseUp.mask, kind: .mouseUp, hostWindow: window, location: mouseLocation) }

    func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
}

extension AccountMediaTests {
    private static let window = PortableWindow(size: TelegramStart.size)
    private static let chatList: StartContext = {
        StartTheme.install { .standart }
        LoomPictureBackends.current = BlankInkBackend()
        LoomScreenConfiguration.missingLibrary = { _ in }
        let libraries = StartLibraries(shared.accountManager, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }, loomEnvironment: { _ in environment }))
        TelegramPeerAvatars.install()
        ChatListUIHooks.install(.placeholder)
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { shared.isLite($0) }))
        return StartContext(account, shared: shared, window: window, environment: environment)
    }()
    private static let main = MainWindow(chatList, window: window)
    private static let bob = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_003)), group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_100))
    private static let folder: ChatListFilter = {
        var chats = ChatListFilterIncludePeers()
        chats.setPeers([group, bob])
        return .filter(id: 15, title: ChatFolderTitle(text: "Lab", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: true, hasSharedLinks: true, categories: [], excludeMuted: false, excludeRead: false,
                                                                                                                                         excludeArchived: false, includePeers: chats, excludePeers: [], color: nil))
    }()

    private func page(_ id: String, state: [String: Value] = [:], native: [String: Any] = [:], onResult: ((Value) -> Void)? = nil) throws -> LoomScreenController {
        let host = LoomScreens.controller(id, context: Self.chatList, state: state, native: native, onResult: onResult), page = try XCTUnwrap((host as? LoomScreenModal)?.screen ?? host as? LoomScreenController)
        addTeardownBlock { withExtendedLifetime(host) {} }
        page.loadViewIfNeeded(CGRect(origin: .zero, size: TelegramStart.size))
        return page
    }

    private func settles(_ isReady: () -> Bool) -> Bool {
        Self.wait {
            LoomNavigation.LoomHostMotion.advance(to: LoomNavigation.LoomHostMotion.now() + 1)
            return isReady()
        }
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(record)? = value else { return nil }
        return record[key]
    }

    private func texts(_ page: LoomScreenController, _ list: String, _ key: String, of slot: String = "data") -> [String] {
        (field(page.loomView?.runtime.value(of: slot), list)?.asList ?? []).map { field($0, key)?.text ?? "" }
    }

    private func edit(_ change: @escaping (Transaction) -> Void) { _ = Self.outcome(Self.account.postbox.transaction(change)) }

    private func hide(_ chats: [PeerId]) { _ = Self.outcome(HiddenChatsStorage.update(postbox: Self.account.postbox, userId: Self.account.peerId) { _ in HiddenChatsSettings(peerIds: chats) }) }

    private func message(_ id: Int32, in chat: PeerId, thread: PeerId? = nil, _ text: String, at timestamp: Int32, media: [Media] = []) -> StoreMessage {
        StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread?.toInt64(), timestamp: timestamp, flags: [], tags: [], globalTags: [],
                     localTags: [], forwardInfo: nil, authorId: thread ?? chat, text: text, attributes: [], media: media)
    }

    private func press(_ id: String, in page: LoomScreenController) throws {
        let view = try XCTUnwrap(page.loomView), row = try XCTUnwrap(view.element(id: id))
        var target = row.style.onTap == nil ? nil : row
        row.forEachDescendant { if target == nil, $0.style.onTap != nil { target = $0 } }
        view.runtime.perform(action: try XCTUnwrap(target?.style.onTap), on: target)
    }

    func testTheDownloadsPageListsTheFilesFindsOneRemovesItAndClearsTheList() throws {
        let postbox = Self.account.postbox, names = ["Travel plan.txt", "Lab notes.txt"], query = ValuePromise("", ignoreRepeated: true)
        let files = names.enumerated().map { index, name in
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 9_301 + Int64(index)), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_301 + Int64(index), size: 4), previewRepresentations: [],
                              videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: 4, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
        }
        for file in files { postbox.mediaBox.storeResourceData(file.resource.id, data: Data("text".utf8), synchronous: true) }
        let messages = files.enumerated().map { message(901 + Int32($0), in: Self.bob, "", at: 1_700_000_000 + Int32($0), media: [$1]) }
        edit { _ = $0.addMessages(messages, location: .UpperHistoryBlock) }
        for (file, stored) in zip(files, messages) {
            guard case let .Id(id) = stored.id else { continue }
            _ = Self.outcome(addRecentDownloadItem(postbox: postbox, item: RecentDownloadItem(messageId: id, resourceId: file.resource.id.stringRepresentation, timestamp: stored.timestamp, isSeen: false)))
        }

        let page = try self.page("chatlist.downloads", native: ["search": query.get()])
        XCTAssertTrue(settles { texts(page, "recent", "status") == ["local", "local"] })
        XCTAssertEqual(Set(texts(page, "recent", "fileName")), Set(names))
        let ids = Dictionary(uniqueKeysWithValues: zip(texts(page, "recent", "fileName"), texts(page, "recent", "id")))
        let plan = try XCTUnwrap(ids[names[0]]), notes = try XCTUnwrap(ids[names[1]])
        XCTAssertTrue(settles { page.loomView?.element(id: plan) != nil && page.loomView?.element(id: notes) != nil })
        XCTAssertEqual(Self.outcome(recentDownloadItems(postbox: postbox) |> filter { $0.allSatisfy(\.isSeen) }).value?.count, 2)

        query.set("tra")
        XCTAssertTrue(settles { page.loomView?.element(id: notes) == nil })
        XCTAssertNotNil(page.loomView?.element(id: plan))
        query.set("")
        XCTAssertTrue(settles { page.loomView?.element(id: notes) != nil })

        page.set("menuFor", .string(notes))
        XCTAssertTrue(page.handle("rowMenu", ["delete"]))
        XCTAssertTrue(settles { texts(page, "recent", "id") == [plan] })
        XCTAssertNil(postbox.mediaBox.completedResourcePath(files[1].resource))
        XCTAssertNotNil(postbox.mediaBox.completedResourcePath(files[0].resource))

        try press("recentHeader", in: page)
        XCTAssertTrue(settles { texts(page, "recent", "id").isEmpty })
        XCTAssertNotNil(postbox.mediaBox.completedResourcePath(files[0].resource))
    }

    func testThePageOfSavedMessagesShowsItsChatsWithoutTheHiddenOnes() throws {
        let account = Self.account!, chats = [Self.friend, Self.bob], texts = ["The recipe", "A song"]
        let messages = chats.indices.map { message(911 + Int32($0), in: account.peerId, thread: chats[$0], texts[$0], at: 1_700_000_100 + Int32($0)) }
        let boundary = StoredPeerThreadCombinedState.Index(timestamp: 1, threadId: 1, messageId: 1)
        edit {
            _ = $0.addMessages(messages, location: .UpperHistoryBlock)
            $0.setPeerThreadCombinedState(peerId: account.peerId, state: StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: boundary))
        }
        let page = try self.page("chatlist.savedpeers")
        func shows(_ key: String, _ values: [String]) -> Bool { settles { self.texts(page, "items", key).reversed() == values } }
        XCTAssertTrue(shows("title", ["Bob Marley", "Alice Cooper"]))
        XCTAssertTrue(shows("text", ["A song", "The recipe"]))
        XCTAssertTrue(shows("pinned", ["false", "false"]))

        edit { $0.setPeerPinnedThreads(peerId: account.peerId, threadIds: [Self.friend.toInt64()]) }
        XCTAssertTrue(shows("title", ["Alice Cooper", "Bob Marley"]))
        XCTAssertTrue(shows("pinned", ["true", "false"]))

        hide([Self.friend])
        XCTAssertTrue(shows("title", ["Bob Marley"]))
        hide([])
        XCTAssertTrue(shows("title", ["Alice Cooper", "Bob Marley"]))
    }

    private func hooks() -> LoomAppDataAccountHooks {
        var hooks = LoomAppDataAccountHooks(context: Self.chatList, visibility: LoomAppDataAccountHooks.visibility(Self.account))
        hooks.connect(Self.chatList)
        return hooks
    }

    private func link(_ name: String) -> ExportedChatFolderLink { ExportedChatFolderLink(title: name, link: "https://t.me/addlist/" + name, peerIds: [Self.group], isRevoked: false) }

    func testThePageOfASharedFolderListsItsLinksAndStopsAtTheLimit() throws {
        let links = ["one", "two", "three"].map(link), page = try self.page("folder.sharing", native: ["content": JoinCloudFolderMode.sharedLinks(filter: Self.folder, links: links)])
        var refused: PremiumLimitKind?
        AppActions.register(.featureShowPremiumLimit) { _, input in refused = input.0 }
        func names() -> [String] { (page.loomView?.runtime.value(of: "invitations")?.asList ?? []).map { field($0, "title")?.text ?? "" } }
        XCTAssertTrue(settles { names() == ["one", "two", "three"] })
        try press("createLink", in: page)
        XCTAssertTrue(settles { refused != nil })
        guard case .sharedInvites? = refused else { return XCTFail("\(String(describing: refused))") }

        let shared = try XCTUnwrap(hooks().sharedFolder(LoomCall(origin: page.loomView) { _, _ in }))
        XCTAssertEqual(shared.link("two"), links[1])
        XCTAssertEqual(Self.outcome(shared.limits(["two"])).value?.limitInvites, false)
        shared.change("two", nil)
        XCTAssertTrue(settles { names() == ["one", "three"] })
    }

    func testAChosenFolderOfALinkShowsItsChatsAndOpensInTheChatList() throws {
        _ = Self.main
        _ = Self.outcome(Self.chatList.engine.peers.updateChatListFiltersInteractively { _ in [.allChats, Self.folder] })
        let group = try XCTUnwrap(Self.outcome(Self.account.postbox.loadedPeerWithId(Self.group)).value), id = String(Self.group.toInt64())
        let content = ChatFolderLinkContents(localFilterId: nil, title: ChatFolderTitle(text: "Lab", entities: [], enableAnimations: false), peers: [EnginePeer(group)], alreadyMemberPeerIds: [], memberCounts: [:])
        let page = try self.page("folder.sharing", native: ["content": JoinCloudFolderMode.join(slug: "lab", content: content)])
        XCTAssertTrue(settles { field(page.loomView?.runtime.value(of: "counts"), id) == 3 })
        XCTAssertEqual(hooks().sharedFolder(LoomCall(origin: page.loomView) { _, _ in })?.slug, "lab")

        let list = try XCTUnwrap(MainShellCore<StartContext>.owner(of: Self.chatList.bindings.mainController())).chatList
        XCTAssertTrue(settles { list.filterValue.tabs.contains(Self.folder) })
        XCTAssertTrue(page.handle("joined", [["name": "Lab", "joinedCount": 0, "folderId": 15]]))
        XCTAssertTrue(settles { list.filterValue.filter == Self.folder })
    }

    private static let community = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_300))

    private func community(_ flags: TelegramCommunityFlags, chats: [PeerId], requests: Int32? = nil) throws -> LoomScreenController {
        _ = Self.main
        let id = Self.community, peers = try chats.reduce(into: [:]) { $0[$1] = EnginePeer(try XCTUnwrap(Self.outcome(Self.account.postbox.loadedPeerWithId($1)).value)) }
        let community = TelegramCommunity(id: id, accessHash: nil, title: "Lab town", photo: [], creationDate: 0, participationStatus: .member, flags: flags, collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        let links = CachedCommunityData(about: nil, photo: nil, linkedPeers: chats.map { .init(peerId: $0, visible: true, canViewHistory: true) }, adminsCount: nil, pendingRequests: requests, peerStatusSettings: nil)
        AppActions.register(.featureCommunityViewSnapshot) { _, request in .single(CommunityViewSnapshot(community: request.0 == id ? community : nil, cachedData: links, peers: peers, memberCounts: [:], previews: [:])) }
        let page = try self.page("chatlist.community", state: ["communityId": .string(String(id.toInt64()))])
        XCTAssertTrue(settles { texts(page, "items", "id") == chats.map { String($0.toInt64()) } })
        return page
    }

    func testThePageOfACommunityShowsItsChatsWithoutTheHiddenOnes() throws {
        let page = try community([.isCreator], chats: [Self.friend, Self.bob])
        XCTAssertEqual(texts(page, "items", "title"), ["Alice Cooper", "Bob Marley"])
        XCTAssertEqual(field(page.loomView?.runtime.value(of: "data"), "title"), "Lab town")
        let dialogs = try XCTUnwrap(hooks().communityDialogs(LoomCall(origin: page.loomView) { _, _ in }))
        XCTAssertTrue(dialogs.id == Self.community && dialogs.admin() && dialogs.peer(Self.bob)?.id == Self.bob)

        hide([Self.friend])
        XCTAssertTrue(settles { texts(page, "items", "title") == ["Bob Marley"] })
        hide([])
        XCTAssertTrue(settles { texts(page, "items", "title").count == 2 })
    }

    private func opens(_ id: String, _ action: () throws -> Void) rethrows -> Bool {
        let usual = LoomScreenConfiguration.missingScreen
        var missing: String?
        LoomScreenConfiguration.missingScreen = { missing = $0 }
        defer { LoomScreenConfiguration.missingScreen = usual }
        try action()
        return settles {
            let modal = LoomModals.controllers(in: Self.window).last as? LoomScreenModal
            modal?.close()
            return [missing, modal?.screen.screenId, (Self.main.pages.controller as? LoomScreenController)?.screenId].contains(id)
        }
    }

    func testAnAdministratorOpensTheRequestsTheSettingsAndTheChoiceOfAChat() throws {
        let page = try community([.isCreator], chats: [Self.friend], requests: 2)
        XCTAssertTrue(settles { page.loomView?.element(id: "pending") != nil && page.loomView?.element(id: "add") != nil })
        XCTAssertTrue(try opens("community.requests") { try press("pending", in: page) })
        XCTAssertTrue(opens("community.edit") { page.handle("communityMenu", ["edit"]) })
        XCTAssertTrue(try opens("app.peer_picker") { try press("add", in: page) })
        XCTAssertTrue(opens("community.add") {
            page.handle("communityViewChatPicked", ["-1"])
            page.handle("communityViewChatPicked", [.string(String(Self.bob.toInt64()))])
        })
    }

    func testTheChatsAndTheFoundMessagesOfACommunityOpen() throws {
        let topics = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_302)), bob = String(Self.bob.toInt64())
        edit {
            $0.updatePeersInternal([TelegramChannel(id: topics, accessHash: nil, title: "Lab topics", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum],
                                                    restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                                    profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)]) { $1 }
        }
        let page = try community([], chats: [Self.friend, Self.bob, topics])
        var log: [String] = []
        AppActions.register(.chatOpen) { _, chat in log.append("chat \(chat.location.peerId.toInt64())") }
        AppActions.register(.chatFocusMessage) { _, input in
            log.append("message \(input.1.messageId.id) in \(input.0.toInt64())")
            return true
        }
        AppActions.register(.chatFocusOrInvokeTopic) { _, input in
            log.append("topic \(input.1) at \(input.3?.id ?? 0)")
            return true
        }
        AppActions.register(.chatShowHashtagSearchMessages) { _, input in log.append("\(input.0) \(input.1)") }

        page.handle("open", [.string(bob)])
        page.set("matches", ["peers": [], "messages": [["id": .string(bob), "namespace": 0, "message": 901, "isForum": false, "threadId": 5], ["id": .string(bob), "namespace": 0, "message": 902, "isForum": true, "threadId": 5]],
                             "loading": false, "completed": true])
        for id in [901, 902] { page.handle("searchResult", [.string("message-\(bob)-0-\(id)")]) }
        XCTAssertEqual(log, ["chat " + bob, "message 901 in " + bob, "topic 5 at 902"])

        page.handle("globalSearch", ["#lab", "", true])
        for (filter, entry) in [("publicPosts", "lab false"), ("myMessages", "lab true")] {
            page.handle("searchFilter", [.string(filter)])
            XCTAssertTrue(settles {
                page.handle("showTaggedMessages")
                return log.last == entry
            })
        }

        let list = Self.chatList.mainNavigation
        page.handle("open", [.string(String(topics.toInt64()))])
        XCTAssertTrue(settles { chatListBinding(list.controller)?.mode == .forum(topics, true, false) })
        list.back(animated: false)
    }

    func testTheMenusOfTheChatsOfACommunityAct() throws {
        let page = try community([], chats: [Self.friend, Self.bob]), choice: Value = ["openInWindow"]
        var windows: [PeerId] = []
        AppActions.register(.chatListOpenPeerInNewWindow) { _, id in windows.append(id) }
        func opensAWindow(for chat: PeerId) -> Bool {
            settles {
                guard windows.last != chat else { return true }
                page.handle("rowMenuHover", [choice])
                XCTAssertNotEqual(windows.last, chat)
                page.handle("rowMenuPick", [choice])
                return false
            }
        }
        page.set("matches", ["peers": [["id": .string(String(Self.bob.toInt64())), "title": "Bob Marley"]], "messages": [], "loading": false, "completed": true])
        page.handle("menu", [.string(String(Self.friend.toInt64()))])
        XCTAssertTrue(opensAWindow(for: Self.friend))
        page.handle("searchMenu", [.string("peer-\(Self.bob.toInt64())")])
        XCTAssertTrue(opensAWindow(for: Self.bob))
        XCTAssertEqual(Self.outcome(Self.chatList.engine.peers.recentlySearchedPeers()).value?.map(\.peer.peerId), [Self.bob])
    }

    func testThePageOfAFolderLinkKnowsWhichChatsCanBeShared() throws {
        let old = link("one"), new = link("new"), updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = { _, _ in }
        let page = try self.page("folder.sharelink", native: ["filter": Self.folder, "link": old, "updated": updated])
        XCTAssertTrue(settles { texts(page, "peers", "id") == [Self.group, Self.bob].map { String($0.toInt64()) } })
        XCTAssertEqual(texts(page, "peers", "eligible"), ["true", "false"])

        let call = LoomCall(origin: page.loomView) { _, _ in }, binding = try XCTUnwrap(call.host() as FolderLinkBinding?), scope = try XCTUnwrap(hooks().folderLink(call))
        XCTAssertEqual(scope.id, 15)
        scope.result(new)
        XCTAssertTrue(binding.saved == new && !binding.deleted)
        scope.result(nil)
        XCTAssertTrue(binding.saved == nil && binding.deleted)
    }

    func testTheQuickSwitcherListsTheLastChatsAndTheAccounts() throws {
        for chat in [Self.friend, Self.bob] { Self.chatList.addRecentlyUsedPeer(peerId: chat) }
        let chats = try self.page("quick.switcher"), accounts = try self.page("quick.switcher", state: ["mode": "accounts"])
        XCTAssertTrue(settles { texts(chats, "recent", "title", of: "list") == ["Bob Marley", "Alice Cooper"] })
        XCTAssertTrue(settles { texts(accounts, "peers", "title", of: "list") == ["Media Lab"] })
    }

    func testASignInOnAWebsiteOffersTheAccounts() throws {
        let account = Self.account!, bot = try XCTUnwrap(Self.outcome(account.postbox.loadedPeerWithId(Self.bob)).value), me = try XCTUnwrap(Self.outcome(account.postbox.loadedPeerWithId(account.peerId)).value)
        let data = LoginWidgetData(domain: "example.com", bot: EnginePeer(bot), clientData: nil, flags: [], subject: .url(url: "https://example.com", inAppOrigin: nil), userIdHint: account.peerId)
        let page = try self.page("auth.loginwidget", state: ["prompt": ["domain": "example.com", "bot": "Bob"]], native: ["login": LoginWidgetBinding(data: data)]), id = String(account.id.int64)
        XCTAssertTrue(settles { texts(page, "items", "name", of: "accounts") == ["Media Lab"] })
        XCTAssertEqual(field(page.loomView?.runtime.value(of: "accounts"), "preferred")?.text, id)

        let call = LoomCall(origin: page.loomView) { _, _ in }, widget = try XCTUnwrap(hooks().loginWidget(call)), usual = Platform.current
        XCTAssertTrue(widget.bot.id == Self.bob && widget.userIdHint == account.peerId)
        Self.window.root.addSubview(page.view)
        Platform.install(Platform.headless(input: DesktopInput(host: Click(in: Self.window))))
        defer {
            LoomMenuPresenter.closeAll()
            Platform.install(usual)
            page.view.removeFromSuperview()
        }
        widget.chooseAccount([(account, me, true)], "accountPicked", id, call)
        XCTAssertTrue(LoomMenuPresenter.isShown)
    }

    func testANewGroupComesBackOnlyToThePageThatAskedForIt() throws {
        let pages = Self.main.pages, asking = try self.page("chatlist.savedpeers"), other = try self.page("chatlist.savedpeers"), id = Self.group
        var created: [PeerId] = []
        for (top, expected) in [(asking, [id]), (other, [id])] {
            pages.push(top)
            XCTAssertTrue(settles { pages.controller === top })
            hooks().createSupergroup("Lab chat", LoomCall(origin: asking.loomView) { _, _ in }) { created.append($0) }
            XCTAssertTrue(settles { (pages.controller as? LoomScreenController)?.screenId == "group.create" })
            let form = try XCTUnwrap(pages.controller as? LoomScreenController)
            XCTAssertEqual(form.loomView?.runtime.value(of: "name"), "Lab chat")
            XCTAssertEqual(form.loomView?.runtime.value(of: "supergroup"), true)
            form.onPublish?(.list([.string(String(id.toInt64()))]))
            _ = Self.outcome(Signal<Bool, NoError>.single(true) |> deliverOnMainQueue)
            XCTAssertEqual(created, expected)
        }
    }
}
