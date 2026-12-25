import ChatListUI
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import XCTest

private final class Stage {
    let window = PortableWindow(size: TelegramStart.size), context: StartContext

    init(_ shared: StartShared, _ account: Account) {
        StartTheme.install { .standart }
        let window = window, libraries = StartLibraries(shared.accountManager, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }, loomEnvironment: { _ in environment }))
        context = StartContext(account, shared: shared, window: window, environment: environment)
    }
}

extension AccountMediaTests {
    private static let stage = Stage(shared, account)
    private static let group = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_300)), accessHash: nil, title: "Lab", username: nil, photo: [], creationDate: 0, version: 0,
                                               participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isCreator], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                                               usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                               subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)

    private func opens(_ screen: String, _ action: (StartContext) -> Void) throws -> LoomScreenModal {
        let window = Self.stage.window, earlier = LoomModals.controllers(in: window)
        action(Self.stage.context)
        var page: LoomScreenModal?
        _ = Self.wait(20) {
            page = LoomModals.controllers(in: window).first { modal in !earlier.contains { $0 === modal } } as? LoomScreenModal
            return page != nil
        }
        let opened = try XCTUnwrap(page, "\(screen) is not on the window")
        XCTAssertEqual(opened.screen.screenId, screen)
        return opened
    }

    private func value(_ name: String, of page: LoomScreenController) -> Value? { page.loomView?.runtime.value(of: name) }

    private func options(of page: LoomScreenController) -> [LoomRecord] {
        guard case let .record(shown)? = value("page", of: page) else { return [] }
        return (shown["options"]?.asList ?? []).compactMap { option -> LoomRecord? in
            guard case let .record(fields) = option else { return nil }
            return fields
        }
    }

    func testAReportOfAMessageAsksForTheReasonAndThenForAComment() throws {
        let message = MessageId(peerId: Self.friend, namespace: Namespaces.Message.EphemeralLocal, id: 1)
        let report = try opens("report.complicated") { AppActions.perform(.featureReportContent, $0, (.messages([message]), "Report Message")) }
        XCTAssertEqual(value("title", of: report.screen), "Report Message")
        let reasons = options(of: report.screen)
        XCTAssertEqual([reasons.first?["text"], reasons.last?["text"]], ["Spam", "Other"])
        report.screen.handle("choose", [.record(try XCTUnwrap(reasons.last))])
        XCTAssertTrue(Self.wait(20) { report.currentPage !== report.screen })
        guard case let .record(next)? = value("page", of: report.currentPage) else { return XCTFail("the next step is empty") }
        XCTAssertEqual(next["kind"], "comment")
    }

    func testAReportOfAnAdSendsTheChosenReason() throws {
        var sent: [SponsoredReportOption] = []
        let choices = [SponsoredReportOption(text: "Spam", id: Data([1])), SponsoredReportOption(text: "Scam", id: Data([2]))]
        let report = try opens("report.complicated") {
            AppActions.perform(.featureShowSponsoredReport, $0, ($0.window, "What is wrong?", nil, "Report Ad", SponsoredReportPage(title: "Reasons", options: choices), { sent.append($0); return .single(nil) }))
        }
        XCTAssertEqual(value("heading", of: report.screen), "What is wrong?")
        report.screen.handle("choose", [.record(try XCTUnwrap(options(of: report.screen).last))])
        XCTAssertTrue(Self.wait(20) { !sent.isEmpty })
        XCTAssertEqual(sent, [choices[1]])
    }

    func testTheOwnerOfAGroupCanRestrictAndBanAMember() throws {
        let member = try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { $0.getPeer(Self.friend) }).value ?? nil)
        XCTAssertEqual(AppActions.perform(.featureParticipantModerationMenuItems, Self.stage.context, (Self.group, member, nil))?.count, 2)
    }

    func testOnePinnedChatTooManyShowsTheLimitOfPremium() throws {
        let postbox = Self.account.postbox, usual = Self.outcome(postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.appConfiguration) }).value ?? nil
        var limited = AppConfiguration.defaultValue
        limited.data = .dictionary(["dialogs_pinned_limit_default": .number(1)])
        _ = Self.outcome(postbox.transaction { transaction -> Void in
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in PreferencesEntry(limited) }
            transaction.setPinnedItemIds(groupId: .root, itemIds: [.peer(Self.account.peerId)])
        })
        defer {
            _ = Self.outcome(postbox.transaction { transaction -> Void in
                transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in usual }
                transaction.setPinnedItemIds(groupId: .root, itemIds: [])
            })
        }
        let limit = try opens("premium.limit") { ChatListRowItem.togglePinned(context: $0, peerId: Self.friend, mode: .chat, filter: .allChats, associatedGroupId: .root) }
        var shown: LoomRecord?
        XCTAssertTrue(Self.wait(20) {
            guard case let .record(data)? = value("data", of: limit.screen), data["ready"] == .bool(true) else { return false }
            shown = data
            return true
        })
        XCTAssertEqual([shown?["kind"], shown?["pinnedCount"]], ["dialog_pinned", 1])
    }

    func testANewChannelOverTheLimitShowsTheInactiveOnes() throws {
        let creation = try XCTUnwrap(LoomScreens.controller("channel.create", context: Self.stage.context) as? LoomScreenController)
        let inactive = try opens("channel.inactive") { _ in creation.onPublish?(.string("inactiveChannels")) }
        XCTAssertEqual(value("reason", of: inactive.screen), "Create.ChannelsTooMuch")
    }

    func testTheWelcomeMessagesOfAGroupHaveTheirChat() {
        XCTAssertEqual(AppActions.perform(.chatWelcomeContents, Self.stage.context, Self.group.id)?.kind, .welcomeMessages)
    }
}
