import AppAnalytics
import AppWiring
import ChatCore
import ChatInputText
import Foundation
import LoomCore
import Postbox
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class StoriesWiringTests: WiringTestCase {
    override func setUp() {
        super.setUp()
        StoriesWiring.install()
    }

    override func tearDown() {
        StoriesHooks.install(.placeholder)
        AppActions.unregister(.featurePreloadStoryMedia)
        AppActions.unregister(.featureShowStories)
        AppActions.unregister(.featureShowStoryCreator)
        AppActions.unregister(.featurePushArchivedStories)
        super.tearDown()
    }

    private func missing(_ hooks: StoriesHooks) -> [String] {
        Mirror(reflecting: hooks).children.compactMap { child in
            let value = Mirror(reflecting: child.value)
            return value.displayStyle == .optional && value.children.isEmpty ? child.label : nil
        }
    }

    func testNoPartOfTheStoriesIsLeftWithoutItsSource() {
        XCTAssertEqual(missing(StoriesHooks()).count, 12)
        XCTAssertEqual(missing(.shared), [])
    }

    func testEveryWayIntoTheStoriesIsRegistered() {
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStories))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertTrue(AppActions.isRegistered(.featurePushArchivedStories))
    }

    func testTheEmojiRuleOfTheMacIsTheOneThatRunsInTheViewer() {
        XCTAssertEqual(StoriesHooks().fixUndefinedEmojies("\u{2665}", []).text, "\u{2665}")
        XCTAssertEqual(StoriesHooks.shared.fixUndefinedEmojies("\u{2665}", []).text, "\u{2764}\u{FE0F}")
    }

    func testAReplyToAStoryIsWrittenInAChatOfItsOwn() throws {
        let context = try account(), session = StoriesHooks.shared.makeStoryChatSession(context, Analytics.shared.unresolvedContext())
        defer { session.clean() }
        let interaction = try XCTUnwrap(session.underlyingObject as? ChatInteraction)
        var texts: [String] = [], states: [String] = []
        session.onSendPlainText = { texts.append($0) }
        session.onInputStateChanged = { state, _, _, _, _ in states.append(state.inputText) }
        let observing = session.startObservingInput()
        defer { observing.dispose() }

        interaction.sendPlainText("hello")
        XCTAssertEqual(texts, ["hello"])
        session.updateEffectiveInputState(ChatTextInputState(inputText: "a reply", selectionRange: 7 ..< 7, attributes: []))
        waitUntil("The typed reply reaches the viewer") { states.last == "a reply" }
    }

    func testAPersonFromTheListOfViewersOpensTheChat() throws {
        watch("chat.screen")
        let context = try account(), friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777_003))
        StoriesHooks.shared.openStoryChat(context, friend, nil, nil)
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["peerId"] }, [.int(Int(friend.toInt64()))])
    }
}
