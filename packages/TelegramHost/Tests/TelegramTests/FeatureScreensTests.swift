import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
@testable import TelegramStart
import ThemeTestSupport
import XCTest

final class FeatureScreensTests: XCTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
    private static let me = peerId(Namespaces.Peer.CloudUser, 7_770_001), friend = peerId(Namespaces.Peer.CloudUser, 7_770_002)
    private static let group = peerId(Namespaces.Peer.CloudGroup, 7_770_100), channel = peerId(Namespaces.Peer.CloudChannel, 7_770_200), community = peerId(Namespaces.Peer.CloudChannel, 7_770_300)
    private static var usual: PlatformServicing!, start: TelegramStart!, problem = "the chats are not open"

    private static var navigation: LoomNavigationHost? { start?.window.rootController as? LoomNavigationHost }
    private static var context: StartContext? { (navigation?.empty as? LoomScreenController)?.account as? StartContext }

    private static func peerId(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId { PeerId(namespace: namespace, id: ._internalFromInt64Value(id)) }

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless())
        LoomPictureBackends.current = BlankInkBackend()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size, isDark: false, warn: { problem = $0 })
            start.start(sample: folder.path)
            _ = wait { context != nil }
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        if let usual { Platform.install(usual) }
        temporaryMediaFolder = NSTemporaryDirectory()
        try? FileManager.default.removeItem(at: folder)
    }

    private static func wait(until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 60)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    private func page(_ id: String) throws -> LoomScreenController {
        var page: LoomScreenController?
        _ = Self.wait {
            let cards = LoomModals.controllers(in: Self.start.window).compactMap { ($0 as? LoomScreenModal)?.screen }
            page = (cards + [Self.navigation?.controller as? LoomScreenController].compactMap { $0 }).last { $0.screenId == id }
            return page != nil
        }
        return try XCTUnwrap(page, "\(id): \(Self.problem)")
    }

    private func store(_ change: @escaping (Transaction) -> Void) throws {
        let stored = expectation(description: "The account keeps the change")
        _ = try XCTUnwrap(Self.context, Self.problem).account.postbox.transaction(change).start(completed: { stored.fulfill() })
        wait(for: [stored], timeout: 30)
    }

    private func value(_ name: String, _ page: LoomScreenController) -> Value? { page.loomView?.runtime.value(of: name) }
    private func field(_ name: String, _ record: Value?) -> Value? {
        guard case let .record(fields)? = record else { return nil }
        return fields[name]
    }
    private func argument(_ id: PeerId) -> Value { .string(String(id.toInt64())) }

    func testAnAdminOfAGroupOpensFromTheListOfAdmins() throws {
        let admins = CachedGroupParticipants(participants: [.creator(id: Self.me, rank: nil), .admin(id: Self.friend, invitedBy: Self.me, invitedAt: 1, rank: nil)], version: 1)
        try store { $0.updatePeerCachedData(peerIds: [Self.group]) { _, _ in CachedGroupData().withUpdatedParticipants(admins) } }
        XCTAssertTrue(Self.start.open("channel.admins", state: ["peerId": argument(Self.group)]))
        let list = try page("channel.admins")
        XCTAssertTrue(Self.wait { field("admins", value("data", list))?.asList?.count == 2 })
        XCTAssertTrue(list.handle("open", [argument(Self.friend)]))
        XCTAssertEqual(value("adminId", try page("channel.admin")), argument(Self.friend))
    }

    func testTheRecentActionsOfAChannelOpenFromTheListOfAdmins() throws {
        _ = try XCTUnwrap(Self.context, Self.problem)
        XCTAssertTrue(Self.start.open("channel.admins", state: ["peerId": argument(Self.channel)]))
        XCTAssertTrue(try page("channel.admins").handle("open", ["events"]))
        XCTAssertNotNil(try page("channel.eventlog"))
    }

    func testTheFormForAGiveawayOpensWithItsChannel() throws {
        let context = try XCTUnwrap(Self.context, Self.problem)
        LoomScreens.present("boost.giveaway", context: context, native: ["peerId": Self.channel, "isGroup": false])
        let form = try page("boost.giveaway")
        XCTAssertTrue(Self.wait { field("title", field("peer", value("setup", form))) == "Lab Channel" })
    }

    func testACommunityOpensWithItsChatsAndIsInTheListOfChats() throws {
        let context = try XCTUnwrap(Self.context, Self.problem)
        let town = TelegramCommunity(id: Self.community, accessHash: nil, title: "Lab Town", photo: [], creationDate: 1, participationStatus: .member, flags: [],
                                     collapsedInDialogs: false, adminRights: nil, defaultBannedRights: nil)
        let chats = CachedCommunityData(about: nil, photo: nil, linkedPeers: [.init(peerId: Self.channel, visible: true)], adminsCount: nil, pendingRequests: nil, peerStatusSettings: nil)
        try store {
            $0.updatePeersInternal([town]) { $1 }
            $0.updatePeerCachedData(peerIds: [Self.community]) { _, _ in chats }
        }
        AppActions.perform(.featureShowCommunityView, context, Self.community)
        let page = try page("community.view")
        XCTAssertTrue(Self.wait { field("title", field("chats", value("community", page))?.asList?.first) == "Lab Channel" })
        var snapshot: CommunityViewSnapshot?
        let feed = AppActions.perform(.featureCommunityViewSnapshot, context, (Self.community, false))?.start(next: { snapshot = $0 })
        defer { feed?.dispose() }
        XCTAssertTrue(Self.wait { snapshot?.community?.title == "Lab Town" && snapshot?.peers[Self.channel] != nil })
    }
}
