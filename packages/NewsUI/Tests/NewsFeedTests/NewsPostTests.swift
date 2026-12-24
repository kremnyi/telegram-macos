import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsPostTests: XCTestCase {
    func testAnAlbumIsOnePostWithTheFirstTextAndPreview() throws {
        let photo = NewsFeedFixtures.photo(2)
        let album = [
            NewsFeedFixtures.message(1, text: "", media: [NewsFeedFixtures.photo(1)], attributes: [MediaSpoilerMessageAttribute()]),
            NewsFeedFixtures.message(2, text: "Caption", media: [photo]), NewsFeedFixtures.message(3, media: [NewsFeedFixtures.video(3)]),
        ]
        let entry = NewsFeedFixtures.entry(1, 2, 3, groupingKey: 9)
        let post = try XCTUnwrap(posts([entry], album).first)
        XCTAssertEqual(post.identity, "album_\(NewsFeedFixtures.channel.id.toInt64())_9")
        XCTAssertEqual(post.messageId.id, 1)
        XCTAssertEqual(post.message.text, "Caption")
        XCTAssertEqual(post.mediaMessage?.id.id, 2)
        XCTAssertTrue(post.media === photo)
        XCTAssertEqual(post.albumMessages.map(\.id.id), [1, 2, 3])
        XCTAssertEqual(post.galleryItems.map(\.0.id.id), [2, 3])
    }

    func testMissingRepeatedAndServiceMessagesAreLeftOut() {
        let messages = [NewsFeedFixtures.message(1), NewsFeedFixtures.message(2, media: [TelegramMediaAction(action: .channelMigratedFromGroup(title: "", groupId: NewsFeedFixtures.channel.id))])]
        let entries = [NewsFeedFixtures.entry(3), NewsFeedFixtures.entry(1), NewsFeedFixtures.entry(2), NewsFeedFixtures.entry(1)]
        XCTAssertEqual(posts(entries, messages).map(\.messageId.id), [1])
    }

    func testThePreviewIsAPhotoOrAVideoThatPlaysInPlace() {
        XCTAssertNotNil(newsPreviewMedia(NewsFeedFixtures.message(1, media: [NewsFeedFixtures.photo(1)])))
        XCTAssertNotNil(newsPreviewMedia(NewsFeedFixtures.message(1, media: [NewsFeedFixtures.file(1, []), NewsFeedFixtures.video(1)])))
        XCTAssertNil(newsPreviewMedia(NewsFeedFixtures.message(1, media: [NewsFeedFixtures.file(1, [])])))
        XCTAssertNil(newsPreviewMedia(NewsFeedFixtures.message(1, media: [NewsFeedFixtures.photo(1)], attributes: [MediaSpoilerMessageAttribute()])))
    }

    func testAPostKnowsItsChannel() {
        func post(_ channel: TelegramChannel) -> NewsPost { NewsFeedFixtures.post(NewsFeedFixtures.message(1, peer: channel)) }
        XCTAssertTrue(post(NewsFeedFixtures.channel).isJoined)
        XCTAssertFalse(post(NewsFeedFixtures.channel(8, isMember: false)).isJoined)
        XCTAssertFalse(post(NewsFeedFixtures.channel).isInNews)
        XCTAssertTrue(post(NewsFeedFixtures.channel(8, flags: .isInNews)).isInNews)
    }

    func testAnEditedMessageMakesAnotherPost() {
        let post = NewsFeedFixtures.post(1)
        XCTAssertEqual(post, NewsFeedFixtures.post(1))
        var edited = NewsFeedFixtures.post(NewsFeedFixtures.message(1, version: 1))
        (edited.displayMode, edited.locksDisplayMode) = (post.displayMode, post.locksDisplayMode)
        XCTAssertNotEqual(edited, post)
        var expanded = post
        expanded.isTextExpanded = true
        XCTAssertNotEqual(expanded, post)
        var searched = post
        searched.searchQuery = "text"
        XCTAssertEqual(searched, post)
    }

    func testAnActionCarriesTheRecommendationOfItsMessage() {
        let service = FakeNewsFeedService()
        let recommendation = EngineFeedRecommendation(messageId: NewsFeedFixtures.messageId(2), id: 551, rank: 3)
        let post = NewsFeedFixtures.post(NewsFeedFixtures.message(1), recommendations: [recommendation])
        post.report(.expand, service: service)
        post.report(.expand, service: service, messageId: recommendation.messageId)
        XCTAssertEqual(service.events.map(\.messageId.id), [1, 2])
        XCTAssertEqual(service.events.map(\.surface), [.feed, .feed])
        XCTAssertEqual(service.events.map(\.attribution), [nil, EngineFeedAttribution(recommendation: recommendation, role: .preview)])
    }

    func testFilesAreDocumentsMusicAndVoiceUpToTheLimit() {
        let voice = NewsFeedFixtures.file(1, mimeType: "audio/ogg", [.Audio(isVoice: true, duration: 9, title: nil, performer: nil, waveform: nil)])
        let music = NewsFeedFixtures.file(2, mimeType: "audio/mpeg", [.Audio(isVoice: false, duration: 180, title: "Song", performer: "Band", waveform: nil), .FileName(fileName: "song.mp3")])
        let document = NewsFeedFixtures.file(3, size: 2048, [.FileName(fileName: "report.pdf")])
        let mixed = NewsFeedFixtures.post(NewsFeedFixtures.message(1, media: [voice, NewsFeedFixtures.photo(9), music, NewsFeedFixtures.video(8), document]))
        let files = NewsPostFile.items(mixed)
        XCTAssertEqual(files.map(\.isVoice), [true, false, false])
        XCTAssertEqual(files.map(\.isMusic), [false, true, false])
        XCTAssertEqual(files.map(\.duration), [9, 180, 0])
        guard case let .record(record) = files[1].value(id: 4) else { return XCTFail("Expected a record") }
        XCTAssertEqual(["fileName", "title", "performer", "sizeText"].map { record[$0]?.asString }, ["song.mp3", "Song", "Band", ""])
        XCTAssertEqual(record["id"]?.asInt, 4)
        XCTAssertFalse(files[2].sizeText.isEmpty)
        let album = (1 ... 12).map { NewsFeedFixtures.message($0, media: [document]) }
        XCTAssertEqual(NewsPostFile.items(NewsFeedFixtures.post(album[0], album: album)).map(\.message.id.id), Array(1 ... 10))
    }

    func testThePictureOfACompactRowFillsItsSquare() {
        let square = CGSize(width: 60, height: 60)
        func size(_ width: CGFloat, _ height: CGFloat) -> CGSize? { NewsPictureGeometry.drawingSize(dimensions: CGSize(width: width, height: height), square: square) }
        XCTAssertEqual(size(100, 100), square)
        XCTAssertEqual(size(200, 100), CGSize(width: 120, height: 60))
        XCTAssertEqual(size(100, 200), CGSize(width: 60, height: 120))
        XCTAssertEqual(size(10, 1000), CGSize(width: 60, height: 136))
        XCTAssertNil(size(500, 100))
        XCTAssertNil(size(0, 100))
    }

    private func posts(_ entries: [EngineFeedEntry], _ messages: [Message]) -> [NewsPost] {
        newsPosts(entries, resolved: NewsResolvedMessages(ids: [], messages: Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) }), peers: [NewsFeedFixtures.channel.id: NewsFeedFixtures.channel]))
    }
}
