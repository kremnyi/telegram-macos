import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import NewsFeed
@testable import NewsUI

final class NewsSearchItemsTests: XCTestCase {
    private static let size = CGSize(width: 500, height: 0)

    override func setUp() {
        super.setUp()
        NewsTestTheme.install()
    }

    private static let channel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)

    private static func post(_ id: Int32) -> NewsPost {
        let peer = channel
        let messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id)
        let message = Message(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 - id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "Post \(id)", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        var post = NewsPost(identity: "post\(id)", position: EngineFeedPosition(date: 1_700_000_000 - id, peerId: peer.id, id: id), messageId: messageId, message: message, mediaMessage: nil, media: nil, peer: peer)
        post.displayMode = .expanded
        post.locksDisplayMode = true
        return post
    }

    func testSearchReusesRowsAcrossReordersAndResetsOnNewResults() throws {
        let results = ValuePromise<NewsSearchResults?>(nil, ignoreRepeated: true)
        let presentation = ValuePromise(NewsSearchPresentation(mode: .expanded), ignoreRepeated: true)
        let prepared = Atomic<[NewsPost]>(value: [])
        var latest: NewsSearchItems?
        var ready = expectation(description: "initial")
        let stream = newsSearchItems(results: results.get(), presentation: presentation.get(), initialSize: Atomic(value: Self.size)) { entry, size in
            guard case let .post(post, false, false, nil) = entry.content else {
                XCTFail("Expected an unselected search post")
                return NewsRow(size, stableId: entry.stableId)
            }
            _ = prepared.modify { $0 + [post] }
            return NewsRow(size, stableId: entry.stableId)
        }
        let subscription = stream.start(next: {
            latest = $0
            ready.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ready], timeout: 5)
        XCTAssertEqual(latest?.items.count, 0)
        XCTAssertEqual(latest?.scrollsToTop, false)

        func receive(_ result: NewsSearchResults) throws -> NewsSearchItems {
            ready = expectation(description: result.query)
            results.set(result)
            wait(for: [ready], timeout: 5)
            return try XCTUnwrap(latest)
        }

        let first = Self.post(1)
        let second = Self.post(2)
        let found = try receive(.posts(query: "one", posts: [first, second]))
        XCTAssertTrue(found.scrollsToTop)
        let items = found.items
        let posts = prepared.with { $0 }
        XCTAssertEqual(posts.map(\.searchQuery), ["one", "one"])
        XCTAssertEqual(posts.map(\.surface), [.search, .search])
        XCTAssertEqual(posts.map(\.presentationScope), [2, 2])
        let reordered = try receive(.posts(query: "one", posts: [second, first]))
        XCTAssertFalse(reordered.scrollsToTop)
        XCTAssertTrue(reordered.items[0] === items[1] && reordered.items[1] === items[0])
        let failed = try receive(.failed(query: "two"))
        XCTAssertTrue(failed.items.isEmpty)
        XCTAssertFalse(failed.scrollsToTop)
        let new = try receive(.posts(query: "three", posts: [first]))
        XCTAssertTrue(new.scrollsToTop)
        XCTAssertFalse(new.items[0] === items[0])
        XCTAssertEqual(prepared.with { $0.last?.searchQuery }, "three")
    }
}
