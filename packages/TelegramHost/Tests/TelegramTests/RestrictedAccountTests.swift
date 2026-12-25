import Foundation
@testable import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
@testable import TelegramCore
@testable import TelegramStart
import XCTest

final class RestrictedAccountTests: XCTestCase {
    private static var start: TelegramStart!

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString), usual = Platform.current
    private var ids: [AccountRecordId] = []

    private var root: LoomHostView { Self.start.window.root }
    private var page: LoomScreenController? { shown("sessions.restricted") }
    private var chats: Account? { (((Self.start.window.rootController as? LoomNavigationHost)?.empty as? LoomScreenController)?.account as? StartContext)?.account }

    override func setUpWithError() throws {
        Platform.install(Platform.headless())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ids = try store(["Anna", "Boris"])
        Self.start = try TelegramStart(folder: folder, size: TelegramStart.size, isDark: false) { _ in }
        Self.start.start(first: "settings.litemode")
    }

    override func tearDownWithError() throws {
        Platform.install(usual)
        try FileManager.default.removeItem(at: folder)
    }

    private func store(_ names: [String]) throws -> [AccountRecordId] {
        initializeAccountManagement()
        let key = try DatabaseKey.open(in: folder, secrets: Platform.current.secrets) { _ in }.encryption, proxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}), encryptionParameters: key)
        let ids = try value(manager.transaction { transaction in
            _ = updateProxySettingsInteractively(transaction: transaction) { _ in ProxySettings(enabled: true, servers: [proxy], activeServer: proxy, useForCalls: false) }
            let ids = names.indices.map { transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: Int32($0)))]) }
            transaction.setCurrentId(ids[0])
            return ids
        })
        for (index, name) in names.enumerated() {
            let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_001 + Int64(index)))
            let user = TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                    profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            let state = saved(isRestricted: index == 0)
            try value(accountTransaction(rootPath: folder.path, id: ids[index], encryptionParameters: key, isReadOnly: false) { _, transaction in
                transaction.updatePeersInternal([user]) { $1 }
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: id, state: nil, invalidatedChannels: []))
                transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: state)
            })
        }
        return ids
    }

    private func saved(isRestricted: Bool, prompt: SimBindPromptKind? = nil) -> PreferencesEntry? {
        PreferencesEntry(SavedSimBindState(state: SimBindState(bound: false, primary: false, weak: false, required: true, restricted: isRestricted, prompt: prompt), receivedAt: 0))
    }

    private func save(_ state: PreferencesEntry?, in account: Account) throws {
        try value(account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.simBindState, value: state) })
    }

    private func wait(until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 60)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    private func value<Value, Failure>(_ signal: Signal<Value, Failure>) throws -> Value {
        var value: Value?
        let reads = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
        defer { reads.dispose() }
        _ = wait { value != nil }
        return try XCTUnwrap(value)
    }

    private func shown(_ id: String) -> LoomScreenController? { LoomScreenController.live.allObjects.first { $0.screenId == id && $0.view.window === Self.start.window } }

    private func frozenAccount() throws -> Account {
        XCTAssertTrue(wait { page != nil || chats != nil })
        return try XCTUnwrap((page?.account as? StartContext)?.account, "the chats of the frozen account are open")
    }

    func testAFrozenAccountShowsWhereToConfirmItInsteadOfItsChats() throws {
        XCTAssertEqual(try frozenAccount().id, ids[0])
        let page = try XCTUnwrap(page), view = try XCTUnwrap(page.loomView)
        XCTAssertNil(chats)
        XCTAssertNil(shown("settings.litemode"))
        XCTAssertEqual(view.element(id: "title")?.style.text, "Confirm on your phone")
        XCTAssertTrue(wait { view.element(id: String(ids[1].int64)) != nil })
        XCTAssertNil(view.element(id: String(ids[0].int64)))
        for size in [TelegramStart.size, CGSize(width: 700, height: 500)] {
            Self.start.window.setFrame(CGRect(origin: .zero, size: size), display: true)
            XCTAssertEqual(page.view.frame, CGRect(origin: .zero, size: size))
            XCTAssertEqual(root.hitTest(CGPoint(x: size.width / 2, y: size.height / 2))?.isDescendant(of: page.view), true)
        }
    }

    func testTheChatsOpenOnceTheAccountIsConfirmedAndCloseWhenItIsFrozenAgain() throws {
        let account = try frozenAccount()
        try save(saved(isRestricted: false), in: account)
        XCTAssertTrue(wait { chats === account && page == nil && shown("settings.litemode") != nil })
        try save(saved(isRestricted: true), in: account)
        XCTAssertTrue(wait { chats == nil && (page?.account as? StartContext)?.account === account && shown("settings.litemode") == nil })
    }

    func testAnotherAnswerOfTheServerKeepsThePageOfAFrozenAccount() throws {
        let account = try frozenAccount(), first = page
        try save(saved(isRestricted: true, prompt: .warning), in: account)
        _ = try value(TelegramEngine(account: account).accountData.simBindState() |> filter { $0?.prompt == .warning })
        XCTAssertTrue(page === first)
    }

    func testAnotherAccountOpensFromThePage() throws {
        _ = try frozenAccount()
        let view = try XCTUnwrap(page?.loomView)
        XCTAssertTrue(wait { view.element(id: String(ids[1].int64)) != nil })
        let row = view.rect(of: try XCTUnwrap(view.element(id: String(ids[1].int64))))
        XCTAssertTrue(view.click(at: CGPoint(x: row.midX, y: row.midY)))
        XCTAssertTrue(wait { chats?.id == ids[1] && page == nil })
    }
}
