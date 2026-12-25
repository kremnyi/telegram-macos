import AppAnalytics
import AppWiring
import ChatCore
import ChatInputText
import ChatUI
import Foundation
import ImageCanvasUI
import LoomCore
import Postbox
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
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
        AppActions.unregister(.browserUploadStory)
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
        XCTAssertTrue(AppActions.isRegistered(.browserUploadStory))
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

    func testAFileForAReplyIsAskedForByItsKind() throws {
        let session = StoriesHooks.shared.makeStoryChatSession(try account(), Analytics.shared.unresolvedContext())
        defer { session.clean() }
        let interaction = try XCTUnwrap(session.underlyingObject as? ChatInteraction)
        var kinds: [StoryAttachMediaType?] = [], files = 0
        session.onAttachPhotoOrVideo = { kinds.append($0) }
        session.onAttachFile = { files += 1 }
        interaction.attachPhotoOrVideo(.photo)
        interaction.attachPhotoOrVideo(.video)
        interaction.attachPhotoOrVideo(nil)
        interaction.attachFile(true)
        XCTAssertEqual(kinds, [.photo, .video, nil])
        XCTAssertEqual(files, 1)
    }

    func testAStoryInAChatIsLookedUpAndAMissingOneIsReported() throws {
        let context = try account(), story = StoryId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777_003)), id: 9)
        var hooks = StoriesHooks.shared, asked: [StoryId] = [], missing = 0
        hooks.resolveStory = { asked.append($1); return .single(nil) }
        StoriesHooks.install(hooks)
        AppHooks.chat.showSingleStory(context, story, nil, { missing += 1 }, Analytics.shared.unresolvedContext())
        waitUntil("The chat hears that the story is gone") { missing == 1 }
        XCTAssertEqual(asked, [story])
    }

    func testTheLinkOfADraftIsBackInTheEditor() throws {
        let place = MediaArea.Coordinates(x: 50, y: 40, width: 30, height: 10, rotation: 0, cornerRadius: 0)
        let link = EditImageCanvasLink.migrate(url: "https://telegram.org", title: "Telegram", coordinates: place, referenceSize: CGSize(width: 1080, height: 1920))
        let draft = try EditImageCanvasArchive.encode(paintings: [], entities: [link])
        let restored = try XCTUnwrap(StoriesHooks.shared.restoreStoryCanvas?(draft))
        XCTAssertEqual(restored.mediaAreas.count, 1)
        guard case let .link(_, url)? = restored.mediaAreas.first else { return XCTFail("\(restored.mediaAreas)") }
        XCTAssertEqual(url, "https://telegram.org")
        XCTAssertEqual(restored.forPosting().mediaAreas, restored.mediaAreas)
        XCTAssertEqual(try restored.archive().isEmpty, false)
    }

    func testACaptionHasItsSuggestionsAndItsPaste() throws {
        XCTAssertNotNil(StoriesHooks.shared.makeStoryCaptionSuggestions(try account(), { 100 }, { _ in }))
        XCTAssertTrue(StoriesHooks.shared.makeStoryDocumentPasteCoordinator() is ChatDocumentPasteCoordinator)
    }

    func testAnOpenStoryHasItsPickers() throws {
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { _ in true }))
        installEntertainment { _, _, _, _, _ in }
        let context = try account(), hooks = StoriesHooks.shared
        XCTAssertNotNil(hooks.makeStoryEmojiPopover(context, theme))
        XCTAssertNotNil(hooks.makeStoryEntertainment(context, CGSize(width: 350, height: 350), theme, Analytics.shared.unresolvedContext()))
    }
}
