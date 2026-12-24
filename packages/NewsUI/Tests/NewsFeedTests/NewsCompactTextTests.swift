import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsCompactTextTests: XCTestCase {
    func testALongTextIsCutBetweenCharacters() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let short = newsCompactCut(String(repeating: "a", count: 1000))
        XCTAssertEqual(short.length, 1000)
        XCTAssertFalse(short.text.hasSuffix("…"))
        let long = newsCompactCut(String(repeating: "a", count: 998) + family + "b")
        XCTAssertEqual(long.length, 998)
        XCTAssertEqual(long.text, String(repeating: "a", count: 998) + "…")
    }

    func testASearchSnippetStartsAFewWordsBeforeTheMatch() {
        XCTAssertEqual(newsSearchSnippetStart("Short text with a match", query: "match"), 0)
        XCTAssertEqual(newsSearchSnippetStart("Nothing is found here", query: "match"), 0)
        let text = "The first words of a long post are left out before the MATCH"
        let start = newsSearchSnippetStart(text, query: "match")
        XCTAssertEqual((text as NSString).substring(from: start), "out before the MATCH")
        let compact = compact(text, query: " match ")
        XCTAssertEqual(compact.text, "…out before the MATCH")
        XCTAssertEqual(compact.matches, [NSRange(location: 16, length: 5)])
    }

    func testEveryMatchIsMarkedWithoutCaseAndDiacritics() {
        let compact = compact("Café, cafe and CAFÉ", query: "cafe")
        XCTAssertEqual(compact.matches, [NSRange(location: 0, length: 4), NSRange(location: 6, length: 4), NSRange(location: 15, length: 4)])
        XCTAssertEqual(self.compact("Café", query: "  ").matches, [])
    }

    func testOnlyTheEntitiesOfACompactRowStayAndFollowTheText() {
        let text = "The first words of a long post are left out before the MATCH"
        let entities: [MessageTextEntity] = [
            .init(range: 0 ..< 3, type: .Bold), .init(range: 4 ..< 9, type: .Spoiler), .init(range: 35 ..< 43, type: .Underline),
            .init(range: 39 ..< 43, type: .CustomEmoji(stickerPack: nil, fileId: 5)), .init(range: 55 ..< 60, type: .Strikethrough),
        ]
        let compact = compact(text, entities: entities, query: "match")
        XCTAssertEqual(compact.entities, [.init(range: 1 ..< 4, type: .Underline), .init(range: 16 ..< 21, type: .Strikethrough)])
        XCTAssertEqual(self.compact("One\ntwo", entities: [.init(range: 4 ..< 7, type: .Spoiler)]).entities, [.init(range: 4 ..< 7, type: .Spoiler)])
        XCTAssertEqual(self.compact("One\ntwo").text, "One two")
        let long = String(repeating: "a", count: 1010)
        XCTAssertEqual(self.compact(long, entities: [.init(range: 990 ..< 1000, type: .Spoiler), .init(range: 995 ..< 1005, type: .Spoiler)]).entities, [.init(range: 990 ..< 1000, type: .Spoiler)])
    }

    func testARelativeDateIsReplacedAndMovesWhatFollows() {
        let entities: [MessageTextEntity] = [
            .init(range: 0 ..< 7, type: .Spoiler), .init(range: 8 ..< 11, type: .FormattedDate(format: .relative, date: 60)),
            .init(range: 12 ..< 17, type: .FormattedDate(format: nil, date: 90)), .init(range: 18 ..< 22, type: .Underline), .init(range: 0 ..< 22, type: .Strikethrough),
        ]
        let compact = compact("Updated now later then", entities: entities)
        XCTAssertEqual(compact.text, "Updated date 60 later then")
        XCTAssertEqual(compact.entities.map(\.range), [0 ..< 7, 8 ..< 15, 16 ..< 21, 22 ..< 26, 0 ..< 26])
    }

    func testAPostWithoutTextShowsItsFilesOrTheServiceText() {
        XCTAssertEqual(compact("").text, "service text")
        let file = NewsFeedFixtures.message(1, text: "", media: [NewsFeedFixtures.file(1, [.FileName(fileName: "report.pdf")])])
        XCTAssertEqual(newsCompactText(NewsFeedFixtures.post(file), serviceText: { _ in "service" }, dateText: { _, _ in "" }), .empty)
    }

    func testATranslatedPostUsesTheTranslation() {
        let message = NewsFeedFixtures.message(1, text: "Hallo", attributes: [TranslationMessageAttribute(text: "Hello", entities: [], toLang: "en")])
        var post = NewsFeedFixtures.post(message)
        post.translateTo = "en"
        XCTAssertEqual(newsCompactText(post, serviceText: { _ in "" }, dateText: { _, _ in "" }).text, "Hello")
    }

    func testCustomEmojiIsNotSpokenOutsideSpoilers() {
        let emoji = MessageTextEntityType.CustomEmoji(stickerPack: nil, fileId: 5)
        let text = NewsCompactText(text: "Hi 😀 there 😀\n", entities: [.init(range: 3 ..< 5, type: emoji), .init(range: 12 ..< 14, type: emoji), .init(range: 11 ..< 14, type: .Spoiler)], matches: [])
        XCTAssertEqual(text.spoken, "Hi there 😀")
        XCTAssertEqual(NewsCompactText(text: " plain  text ", entities: [], matches: []).spoken, "plain  text")
    }

    private func compact(_ text: String, entities: [MessageTextEntity] = [], query: String? = nil) -> NewsCompactText {
        var post = NewsFeedFixtures.post(NewsFeedFixtures.message(1, text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)]))
        post.searchQuery = query
        return newsCompactText(post, serviceText: { _ in "service\ntext" }, dateText: { "\($0 == .relative ? "date" : "full") \($1)" })
    }
}
