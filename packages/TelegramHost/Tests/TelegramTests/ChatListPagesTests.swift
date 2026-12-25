import AppWiring
import ChatListUI
import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomNavigation
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramScreenBackend
@testable import TelegramStart
import TelegramUtils
import XCTest

extension AccountMediaTests {
    private static let chatList: StartContext = {
        StartTheme.install { .standart }
        let window = PortableWindow(size: TelegramStart.size), libraries = StartLibraries(shared.accountManager, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }, loomEnvironment: { _ in environment }))
        TelegramPeerAvatars.install()
        ChatListUIHooks.install(.placeholder)
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { shared.isLite($0) }))
        return StartContext(account, shared: shared, window: window, environment: environment)
    }()
    private static let bob = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_003))

    private func page(_ id: String, state: [String: Value] = [:], native: [String: Any] = [:], onResult: ((Value) -> Void)? = nil) throws -> LoomScreenController {
        let page = try XCTUnwrap(LoomScreens.controller(id, context: Self.chatList, state: state, native: native, onResult: onResult) as? LoomScreenController)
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

    private func texts(_ page: LoomScreenController, _ list: String, _ key: String) -> [String] {
        (field(page.loomView?.runtime.value(of: "data"), list)?.asList ?? []).map { field($0, key)?.text ?? "" }
    }

    private func edit(_ change: @escaping (Transaction) -> Void) { _ = Self.outcome(Self.account.postbox.transaction(change)) }

    private func message(_ id: Int32, in chat: PeerId, thread: PeerId? = nil, _ text: String, at timestamp: Int32, media: [Media] = []) -> StoreMessage {
        StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread?.toInt64(), timestamp: timestamp, flags: [], tags: [], globalTags: [],
                     localTags: [], forwardInfo: nil, authorId: thread ?? chat, text: text, attributes: [], media: media)
    }

    private func press(_ id: String, in page: LoomScreenController) throws {
        let view = try XCTUnwrap(page.loomView)
        var target: Element?
        view.element(id: id)?.forEachDescendant { if $0.style.onTap != nil { target = $0 } }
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

        _ = Self.outcome(HiddenChatsStorage.update(postbox: account.postbox, userId: account.peerId) { _ in HiddenChatsSettings(peerIds: [Self.friend]) })
        XCTAssertTrue(shows("title", ["Bob Marley"]))
        _ = Self.outcome(HiddenChatsStorage.update(postbox: account.postbox, userId: account.peerId) { _ in .empty })
        XCTAssertTrue(shows("title", ["Alice Cooper", "Bob Marley"]))
    }
}
