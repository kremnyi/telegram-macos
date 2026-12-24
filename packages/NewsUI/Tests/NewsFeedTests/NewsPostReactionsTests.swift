import Postbox
import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsPostReactionsTests: XCTestCase {
    func testStarsComeFirstThenTheMostUsedReactions() {
        let reactions = [reaction(.builtin("a"), 2), reaction(.builtin("b"), 7), reaction(.stars, 1), reaction(.custom(4), 7)]
        XCTAssertEqual(newsOrderedReactions(reactions).map(\.value), [.stars, .builtin("b"), .custom(4), .builtin("a")])
    }

    func testATapAddsOrRemovesAReactionWithinTheLimit() {
        let message = message([reaction(.builtin("a"), 3, order: 1), reaction(.builtin("b"), 9, order: 0), reaction(.builtin("c"), 1), reaction(.stars, 5, order: 2)])
        XCTAssertEqual(newsUpdatedReactions(message, toggling: .builtin("a"), limit: 3).map(\.reaction), [.builtin("b")])
        XCTAssertEqual(newsUpdatedReactions(message, toggling: .builtin("c"), limit: 3).map(\.reaction), [.builtin("b"), .builtin("a"), .builtin("c")])
        XCTAssertEqual(newsUpdatedReactions(message, toggling: .builtin("c"), limit: 2).map(\.reaction), [.builtin("a"), .builtin("c")])
        XCTAssertEqual(newsUpdatedReactions(message, toggling: .builtin("c"), limit: 0).map(\.reaction), [.builtin("c")])
        XCTAssertEqual(newsUpdatedReactions(NewsFeedFixtures.message(1), toggling: .builtin("a"), limit: 1).map(\.reaction), [.builtin("a")])
    }

    func testACustomReactionTakesItsFileFromTheMessage() {
        let file = NewsFeedFixtures.file(4, [])
        let message = NewsFeedFixtures.message(1, associatedMedia: [file.fileId: file])
        let files = [Int64(4), 5].map { id -> TelegramMediaFile? in
            guard case let .custom(fileId, file)? = newsUpdatedReactions(message, toggling: .custom(id), limit: 1).first, fileId == id else { return nil }
            return file
        }
        XCTAssertTrue(files[0] === file)
        XCTAssertNil(files[1])
    }

    func testAChipIdNamesItsReaction() {
        for value in [MessageReaction.Reaction.builtin("c:1"), .builtin("❤"), .custom(-12)] {
            XCTAssertEqual(NewsPostReactionChip.reaction(NewsPostReactionChip.id(value)), value)
        }
        XCTAssertEqual(NewsPostReactionChip.id(.stars), "s")
        for id in ["s", "c:x", ""] {
            XCTAssertNil(NewsPostReactionChip.reaction(id))
        }
    }

    private func reaction(_ value: MessageReaction.Reaction, _ count: Int32, order: Int? = nil) -> MessageReaction {
        MessageReaction(value: value, count: count, chosenOrder: order)
    }

    private func message(_ reactions: [MessageReaction]) -> Message {
        NewsFeedFixtures.message(1, attributes: [ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: [])])
    }
}
