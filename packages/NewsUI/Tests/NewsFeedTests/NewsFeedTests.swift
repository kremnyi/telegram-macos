import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsFeedTests: XCTestCase {
    func testOnlyAnEmptySuccessfulRefreshAsksForOneMoreBatch() {
        for mask in 0..<64 {
            let requestsBatch = newsForYouLoadsAfterRefresh(wasRefreshing: mask & 1 != 0, isRefreshing: mask & 2 != 0,
                isLoadingMore: mask & 4 != 0, hasPosts: mask & 8 != 0, hasError: mask & 16 != 0, isExhausted: mask & 32 != 0)
            XCTAssertEqual(requestsBatch, mask == 1, "Refresh state flags \(mask)")
        }
    }

    func testForYouLeavesOutRepeatsAndKeepsOneInterestsBlock() {
        let service = FakeNewsFeedService((1 ... 3).map { NewsFeedFixtures.message($0) })
        let posts = [1, 2, 1, 3].map { EngineForYouItem.post(NewsFeedFixtures.entry($0)) }
        XCTAssertEqual(forYou(service, posts), [["interests", "1", "2", "3"]])
        XCTAssertEqual(forYou(service, [posts[0], .interests, posts[1], .interests, posts[2]]), [["1", "interests", "2"]])
        XCTAssertEqual(forYou(service, []), [["interests"]])
    }

    func testTheFirstReadOfALongForYouShowsItsHeadFirst() {
        let ids = (1 ... 25).map { Int32($0) }
        let service = FakeNewsFeedService(ids.map { NewsFeedFixtures.message($0) })
        let items = ids.map { EngineForYouItem.post(NewsFeedFixtures.entry($0)) }
        let names = ["interests"] + ids.map(String.init)
        XCTAssertEqual(forYou(service, items, firstRead: true), [["reading"] + names.prefix(21), names])
        XCTAssertEqual(service.resolved.map(\.count), [25, 20])
        XCTAssertEqual(forYou(service, items, firstRead: false), [names])
        XCTAssertEqual(forYou(service, Array(items.prefix(20)), firstRead: true), [Array(names.prefix(21))])
    }

    func testAddedLeavesOutHiddenChatsAndKnowsWhenItIsRead() {
        let hidden = NewsFeedFixtures.channel(8)
        let service = FakeNewsFeedService([NewsFeedFixtures.message(1), NewsFeedFixtures.message(2, peer: hidden), NewsFeedFixtures.message(3)])
        service.hidden = [hidden.id]
        let entries = [NewsFeedFixtures.entry(1), NewsFeedFixtures.entry(2, peer: hidden), NewsFeedFixtures.entry(3)]
        let feeds = values(newsAddedFeed(service: service, state: .single(added(entries))), count: 1)
        XCTAssertEqual(feeds.first?.posts.map(\.messageId.id), [1, 3])
        XCTAssertEqual(feeds.first?.state.entries.count, 2)
        XCTAssertEqual(feeds.first?.isResolved, true)
        XCTAssertEqual(service.resolved.map { $0.map(\.id) }, [[1, 3]])
    }

    func testAddedOpensAtTheOldestUnreadPostOfItsReadMark() {
        let posts = (1 ... 3).map { NewsFeedFixtures.post($0) }
        func scroll(_ anchor: AddedFeedContext.WindowAnchor, readMark: EngineFeedPosition?) -> AnyHashable? {
            guard case let .bottom(id) = newsAddedScroll(NewsAddedFeed(state: added([], anchor: anchor), posts: posts, isResolved: true), readMark: readMark) else { return nil }
            return id
        }
        XCTAssertEqual(scroll(.readMark, readMark: posts[2].position), "post2")
        XCTAssertNil(scroll(.top, readMark: posts[2].position))
        XCTAssertNil(scroll(.readMark, readMark: posts[0].position))
        XCTAssertNil(scroll(.readMark, readMark: nil))
    }

    func testSearchTellsAFailureFromNoPosts() {
        let service = FakeNewsFeedService([NewsFeedFixtures.message(1)])
        func search() -> NewsSearchResults? { values(newsSearchResults(service: service, query: "text", limit: 50, delay: 0), count: 1).first }
        XCTAssertEqual(search(), .failed(query: "text"))
        service.found = []
        XCTAssertEqual(search(), .posts(query: "text", posts: []))
        service.found = [NewsFeedFixtures.entry(1), NewsFeedFixtures.entry(2)]
        guard case let .posts(query, posts)? = search() else { return XCTFail("Expected posts") }
        XCTAssertEqual(query, "text")
        XCTAssertEqual(posts.map(\.messageId.id), [1])
    }

    private func forYou(_ service: FakeNewsFeedService, _ items: [EngineForYouItem], firstRead: Bool = false) -> [[String]] {
        let state = ForYouFeedContext.State(items: items, isLoadingMore: false, isRefreshing: false, isExhausted: false, hasError: false, didLoadSnapshot: true, lastShownTime: nil)
        return values(newsForYouFeed(service: service, state: .single(state), firstRead: firstRead), count: firstRead && items.count > 20 ? 2 : 1).map { feed in
            (feed.readingHead ? ["reading"] : []) + feed.items.map { $0.post.map { "\($0.messageId.id)" } ?? "interests" }
        }
    }

    private func added(_ entries: [EngineFeedEntry], anchor: AddedFeedContext.WindowAnchor = .top) -> AddedFeedContext.State {
        AddedFeedContext.State(entries: entries, hasNewer: false, hasOlder: false, readMaxPosition: nil, newestKnownPosition: nil, isLoadingInitial: false, isLoadingNewer: false, isLoadingOlder: false, hasError: false, windowGeneration: 0, windowAnchor: anchor, windowReadMarkPosition: nil, didLoadSnapshot: true)
    }

    private func values<T>(_ signal: Signal<T, NoError>, count: Int) -> [T] {
        var values: [T] = []
        let received = expectation(description: "values")
        received.expectedFulfillmentCount = count
        let disposable = (signal |> deliverOnMainQueue).start(next: {
            values.append($0)
            received.fulfill()
        })
        wait(for: [received], timeout: 5)
        disposable.dispose()
        return values
    }
}
