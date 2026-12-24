import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsTranslationTests: XCTestCase {
    func testLanguagesMatchByBaseAndChineseScript() {
        for (lhs, rhs, matches) in [("en", "en_US", true), ("pt-BR", "PT", true), ("en", "de", false), ("zh-TW", "zh-Hant", true), ("zh-CN", "zh_hans", true), ("zh-HK", "zh-SG", false), ("zh", "zh-Hant", true), ("", "", true)] {
            XCTAssertEqual(newsLanguagesMatch(lhs, rhs), matches, "\(lhs) \(rhs)")
            XCTAssertEqual(newsLanguagesMatch(rhs, lhs), matches, "\(rhs) \(lhs)")
        }
    }

    func testAPostIsTranslatedUnlessItsLanguageIsKept() {
        func translates(_ source: String?, to target: String?, keeping kept: [String] = []) -> Bool {
            newsShouldTranslateForYouPost(EngineFeedSettings(excludeArchive: false, filterIds: [], openAdded: false, forYouTranslateToLanguage: target, forYouDoNotTranslateLanguages: kept), sourceLanguage: source)
        }
        XCTAssertFalse(translates("de", to: nil))
        XCTAssertFalse(translates("de", to: ""))
        XCTAssertTrue(translates(nil, to: "en"))
        XCTAssertTrue(translates("", to: "en"))
        XCTAssertTrue(translates("de", to: "en"))
        XCTAssertFalse(translates("en-GB", to: "en"))
        XCTAssertFalse(translates("de-AT", to: "en", keeping: ["fr", "de"]))
        XCTAssertTrue(translates("zh-TW", to: "zh-Hans"))
    }

    func testATranslationReplacesTheTextAndItsEntities() {
        let entities = [MessageTextEntity(range: 0 ..< 5, type: .Bold)]
        let message = NewsFeedFixtures.message(1, text: "Hallo", attributes: [
            TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< 2, type: .Italic)]),
            TranslationMessageAttribute(text: "Hello", entities: entities, toLang: "en"), TranslationMessageAttribute(text: "", entities: [], toLang: "fr"),
        ])
        let translated = newsTranslatedMessage(message, to: "en")
        XCTAssertEqual(translated.text, "Hello")
        XCTAssertEqual(translated.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.map(\.entities), [entities])
        for language in [nil, "fr", "de"] {
            XCTAssertTrue(newsTranslatedMessage(message, to: language) === message)
        }
    }
}
