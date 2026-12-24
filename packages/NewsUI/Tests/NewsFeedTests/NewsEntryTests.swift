import Foundation
import LoomCore
import XCTest
@testable import NewsFeed

final class NewsEntryTests: XCTestCase {
    private let appearance = NewsTestAppearance()

    func testEntriesAreEqualByContentAndOrderedByIndex() {
        XCTAssertEqual(NewsEntry(index: 0, content: .loading(fills: true)), NewsEntry(index: 4, content: .loading(fills: true)))
        XCTAssertNotEqual(NewsEntry(index: 0, content: .loading(fills: true)), NewsEntry(index: 0, content: .loading(fills: false)))
        XCTAssertTrue(NewsEntry(index: 0, content: .loading(fills: false)) < NewsEntry(index: 1, content: .empty(["text": .string("No posts")])))
        XCTAssertEqual(NewsEntry(index: 0, content: .loading(fills: false)).stableId, NewsEntry.loadingStableId)
        XCTAssertEqual(NewsEntry(index: 3, content: .empty(["text": .string("No posts"), "action": .string("retryAdded"), "actionTitle": .string("Retry")])).stableId, AnyHashable("empty"))
    }

    func testScrollFollowsTheRequestedAnchor() {
        let ids: [AnyHashable] = ["a", "b", "c"]
        XCTAssertEqual(describe(newsFeedScroll(.initial, leftIds: [], rightIds: ids, preservesPrepends: true)), "keep")
        XCTAssertEqual(describe(newsFeedScroll(.top, leftIds: ids, rightIds: ids, preservesPrepends: true)), "top")
        XCTAssertEqual(describe(newsFeedScroll(.bottom("b"), leftIds: ids, rightIds: ids, preservesPrepends: true)), "bottom b")
    }

    func testKeepingTheScrollSavesTheVisibleRowsOnlyWhenRowsArePrependedOrReordered() {
        let old: [AnyHashable] = ["a", "b", "c"]
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: old + ["d"], preservesPrepends: true)), "keep")
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: ["n"] + old, preservesPrepends: true)), "saveVisible")
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: ["c", "b", "a"], preservesPrepends: true)), "saveVisible")
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: ["n"] + old, preservesPrepends: false)), "keep")
    }

    func testAPostAndItsFeedbackPanelKeepOnePlace() {
        let post = NewsFeedFixtures.post(1)
        let left = [entry(0, post), entry(1, NewsFeedFixtures.post(2))]
        let panel = NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: false, appearTime: nil))
        XCTAssertNotEqual(panel.stableId, left[0].entry.stableId)
        let update = transition(left, [NewsAppearanceEntry(entry: panel, appearance: appearance), left[1]], scroll: .keep)
        XCTAssertEqual(describe(update.scroll), "keep")
        XCTAssertEqual(update.deleted, [0])
        XCTAssertEqual(update.inserted.map(\.0), [0])
        XCTAssertTrue(update.updated.isEmpty)
    }

    func testAnotherAppearanceUpdatesEveryRowInPlace() {
        let posts = (1 ... 3).map { NewsFeedFixtures.post($0) }
        let left = posts.enumerated().map { entry($0.offset, $0.element) }
        XCTAssertFalse(transition(left, left, scroll: .keep).changesRows)
        let other = NewsTestAppearance()
        let update = transition(left, left.map { NewsAppearanceEntry(entry: $0.entry, appearance: other) }, scroll: .keep)
        XCTAssertTrue(update.onlyUpdates)
        XCTAssertEqual(update.updated.map(\.0), [0, 1, 2])
        XCTAssertTrue(update.updated.allSatisfy { $0.1.width == 500 })
    }

    func testAFirstFeedKeepsThePayloadsNearTheTopOnly() {
        let right = (0 ..< 9).map { entry($0, NewsFeedFixtures.post(Int32($0 + 1))) }
        let built = { (update: NewsFeedUpdate) in update.inserted.map { ($0.1 as? NewsTestPostRow)?.hasPayload == true } }
        XCTAssertEqual(built(transition([], right, scroll: .initial)), (0 ..< 9).map { $0 < 7 })
        XCTAssertEqual(built(transition([], right, scroll: .top)), (0 ..< 9).map { $0 < 7 })
        XCTAssertFalse(built(transition([], right, scroll: .bottom("post9"))).contains(false))
        XCTAssertFalse(built(transition([], right, scroll: .top, releasesFar: false)).contains(false))
        XCTAssertFalse(built(transition([right[0]], right, scroll: .top)).contains(false))
    }

    func testTheOldestUnreadPostIsAboveTheReadMark() {
        let posts = (1 ... 4).map { NewsFeedFixtures.post($0) }
        XCTAssertNil(newsAddedFirstUnreadPost(posts, readMark: nil))
        XCTAssertNil(newsAddedFirstUnreadPost(posts, readMark: posts[0].position))
        XCTAssertEqual(newsAddedFirstUnreadPost(posts, readMark: posts[2].position)?.identity, "post2")
        XCTAssertEqual(newsAddedFirstUnreadPost(posts, readMark: NewsFeedFixtures.post(9).position)?.identity, "post4")
    }

    private func entry(_ index: Int, _ post: NewsPost) -> NewsAppearanceEntry {
        NewsAppearanceEntry(entry: NewsEntry(index: index, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil)), appearance: appearance)
    }

    private func transition(_ left: [NewsAppearanceEntry], _ right: [NewsAppearanceEntry], scroll: NewsScroll, releasesFar: Bool = true) -> NewsFeedUpdate {
        newsTransition(left: left, right: right, initialSize: CGSize(width: 500, height: 100), makeRow: { entry, size in
            guard case let .post(post, _, _, _) = entry.content else { return NewsRow(size, stableId: entry.stableId) }
            return NewsTestPostRow(post, size: size)
        }, scroll: scroll, preservesPrepends: true, releasesFar: releasesFar)
    }

    private func describe(_ scroll: NewsFeedScroll) -> String {
        switch scroll {
        case .keep:
            return "keep"
        case .saveVisible:
            return "saveVisible"
        case .top:
            return "top"
        case let .bottom(id):
            return "bottom \(id)"
        }
    }
}
