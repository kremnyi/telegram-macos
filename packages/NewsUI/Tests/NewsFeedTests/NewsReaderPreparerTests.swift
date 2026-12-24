import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsReaderPreparerTests: XCTestCase {
    private final class FixedRow: NewsRow {
        let fixedHeight: CGFloat

        init(_ size: CGSize, stableId: AnyHashable, height: CGFloat) {
            self.fixedHeight = height
            super.init(size, stableId: stableId)
        }

        override var height: CGFloat {
            fixedHeight
        }
    }

    private let appearance = NewsTestAppearance()
    private var made: [AnyHashable] = []

    override func setUp() {
        super.setUp()
        made = []
    }

    private static func entries(_ count: Int) -> [NewsEntry] {
        (0 ..< count).map { NewsEntry(index: $0, content: .post(post: NewsFeedFixtures.post(Int32($0 + 1)), isActive: false, hidesSeparator: false, feedback: nil)) }
    }

    private func preparer() -> NewsReaderPreparer {
        NewsReaderPreparer(generation: Atomic(value: 0), makeRow: { [weak self] entry, size in
            self?.made.append(entry.stableId)
            return FixedRow(size, stableId: entry.stableId, height: 100)
        })
    }

    private static let size = CGSize(width: 500, height: 0)

    func testPostEntryEqualityUsesContentButIgnoresIndex() {
        let post = NewsFeedFixtures.post(1)
        let entry = NewsEntry(index: 0, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil))
        XCTAssertEqual(entry, NewsEntry(index: 4, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: NewsFeedFixtures.post(2), isActive: false, hidesSeparator: false, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: post, isActive: true, hidesSeparator: false, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: post, isActive: false, hidesSeparator: true, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: NewsPostRowFeedback(swipes: false, fading: false, appearTime: nil))))
        let panel = NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: false, appearTime: nil))
        XCTAssertEqual(panel, NewsEntry(index: 4, content: .feedback(post: post, phase: .asking, fading: false, appearTime: nil)))
        XCTAssertNotEqual(panel, NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: true, appearTime: nil)))
        XCTAssertNotEqual(panel, NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: false, appearTime: 1)))
        XCTAssertNotEqual(panel, NewsEntry(index: 0, content: .feedback(post: post, phase: .done(.hideChannel), fading: false, appearTime: nil)))
        XCTAssertNotEqual(entry, panel)

        let category = EngineInterestCategory(id: 1, title: "News", emoji: nil, emojiFileId: nil)
        let interests = NewsEntry(index: 0, content: .interests(categories: [category], selected: [], touched: false))
        XCTAssertEqual(interests, NewsEntry(index: 4, content: .interests(categories: [category], selected: [], touched: false)))
        XCTAssertNotEqual(interests, NewsEntry(index: 0, content: .interests(categories: [], selected: [], touched: false)))
        XCTAssertNotEqual(interests, NewsEntry(index: 0, content: .interests(categories: [category], selected: [1], touched: false)))
        XCTAssertNotEqual(interests, NewsEntry(index: 0, content: .interests(categories: [category], selected: [], touched: true)))
    }

    func testTheFirstPassBuildsOnlyTheWindowAroundTheTopAndLeavesTheRestPending() throws {
        let preparer = preparer()
        let prepared = try XCTUnwrap(preparer.prepare(NewsReaderPreparerTests.entries(40), appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertEqual(prepared.update.inserted.count, NewsReaderPreparer.firstWindow)
        XCTAssertEqual(prepared.pending, 40 - NewsReaderPreparer.firstWindow)
        XCTAssertEqual(made.count, NewsReaderPreparer.firstWindow)
        XCTAssertTrue(prepared.windowed)
    }

    func testLaterPassesInsertTheRestNearestTheAnchorFirstAsFullRows() throws {
        let preparer = preparer()
        let entries = NewsReaderPreparerTests.entries(40)
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(entries, appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertEqual(prepared.update.inserted.count, 40 - NewsReaderPreparer.firstWindow)
        XCTAssertTrue(prepared.update.inserted.allSatisfy { $0.1 is FixedRow && $0.1.height == 100 })
        XCTAssertTrue(prepared.update.updated.isEmpty)
        XCTAssertEqual(prepared.pending, 0)
        XCTAssertEqual(made.count, 40 - NewsReaderPreparer.firstWindow)
    }

    func testAnUnchangedPassReusesEveryRowAndChangesNothing() throws {
        let preparer = preparer()
        let entries = NewsReaderPreparerTests.entries(20)
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(entries, appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertTrue(prepared.update.inserted.isEmpty && prepared.update.updated.isEmpty && prepared.update.deleted.isEmpty)
        XCTAssertTrue(made.isEmpty)
    }

    func testShadowPreparationResumesAfterItsMinimumBudgetBatch() throws {
        let preparer = preparer()
        let band = NewsReaderBand(anchor: "post4", visible: [], screen: 800)
        _ = try XCTUnwrap(preparer.prepare(Self.entries(8), appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: band, initialSize: Self.size))
        preparer.noteMerged(.expanded)
        let first = preparer.prepareOtherMode(band: band, budget: 0, initialSize: Self.size)
        XCTAssertEqual([first.measured, first.pending, first.rows], [4, 4, 4])
        let second = preparer.prepareOtherMode(band: band, budget: 0, initialSize: Self.size)
        XCTAssertEqual([second.measured, second.pending, second.rows], [4, 0, 8])
        let third = preparer.prepareOtherMode(band: band, budget: 0, initialSize: Self.size)
        XCTAssertEqual([third.measured, third.pending, third.rows], [0, 0, 8])
    }

    func testASupersededPassReturnsNothing() throws {
        let generation = Atomic<Int>(value: 0)
        let preparer = NewsReaderPreparer(generation: generation, makeRow: { entry, size in
            _ = generation.modify { $0 + 1 }
            return FixedRow(size, stableId: entry.stableId, height: 100)
        })
        XCTAssertNil(preparer.prepare(NewsReaderPreparerTests.entries(20), appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
    }

    func testAChangedPostGetsANewRow() throws {
        let preparer = preparer()
        var entries = Self.entries(10)
        _ = try prepare(preparer, entries)
        made = []
        var post = NewsFeedFixtures.post(3)
        post.isTextExpanded = true
        entries[2] = NewsEntry(index: 2, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil))
        let prepared = try prepare(preparer, entries)
        XCTAssertEqual(made, ["post3"])
        XCTAssertEqual(prepared.update.updated.map(\.0), [2])
        XCTAssertTrue(prepared.update.onlyUpdates)
    }

    func testAModeSwitchKeepsTheRowsAndBuildsOnlyTheBand() throws {
        let (preparer, rows) = postRows()
        XCTAssertFalse(try prepare(preparer, Self.posts(.expanded), band: Self.band).switchesMode)
        XCTAssertEqual(rows.with { $0.count }, 12)
        let compact = try prepare(preparer, Self.posts(.compact), band: Self.band)
        XCTAssertTrue(compact.switchesMode)
        XCTAssertEqual(compact.update.updated.count, 12)
        XCTAssertEqual(rows.with { $0.map(\.siblings) }, Array(repeating: 1, count: 12))
        XCTAssertEqual(built(compact), (2 ... 9).map { "post\($0)" })
        XCTAssertTrue(compact.update.updated.allSatisfy { ($0.1 as? NewsTestPostRow)?.post.displayMode == .compact })
        let back = try prepare(preparer, Self.posts(.expanded), band: Self.band)
        XCTAssertEqual([back.created, back.reused], [0, 12])
        XCTAssertTrue(back.update.updated.allSatisfy { row in rows.with { $0.contains { $0 === row.1 } } })
        XCTAssertEqual(preparer.dropOtherMode(), 12)
        XCTAssertEqual(preparer.releasePayloads(keeping: ["post5"]), 11)
        XCTAssertEqual(rows.with { $0.filter(\.hasPayload).map(\.post.identity) }, ["post5"])
    }

    func testAModeSwitchInAnotherWidthMeasuresTheRowsAgain() throws {
        let (preparer, _) = postRows()
        for mode in [NewsDisplayMode.expanded, .compact, .expanded] {
            _ = try prepare(preparer, Self.posts(mode), band: Self.band)
        }
        let wide = try prepare(preparer, Self.posts(.compact), band: Self.band, width: 600)
        XCTAssertEqual([wide.created, wide.reused], [0, 12])
        XCTAssertTrue(wide.update.updated.allSatisfy { $0.1.width == 600 })
        XCTAssertEqual(built(wide), (4 ... 6).map { "post\($0)" })
    }

    func testAnotherFeedStartsAtItsAnchorFromTheTop() throws {
        let preparer = preparer()
        _ = try XCTUnwrap(preparer.prepare(Self.entries(20), appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: Self.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(Self.entries(40), appearance: appearance, feed: 1, priority: NewsReaderPriority(anchor: "post21"), band: NewsReaderBand(), initialSize: Self.size))
        guard case .top = prepared.update.scroll else { return XCTFail("Expected the top") }
        XCTAssertEqual(made, (18 ..< 18 + NewsReaderPreparer.firstWindow).map { AnyHashable("post\($0)") })
        XCTAssertEqual(prepared.update.deleted.count, 15)
    }

    private static let band = NewsReaderBand(anchor: "post5", visible: ["post5"], screen: 200)

    private static func posts(_ mode: NewsDisplayMode) -> [NewsEntry] {
        (1 ... 12).map { NewsEntry(index: $0 - 1, content: .post(post: NewsFeedFixtures.post(Int32($0), mode: mode), isActive: false, hidesSeparator: false, feedback: nil)) }
    }

    private func postRows() -> (NewsReaderPreparer, Atomic<[NewsTestPostRow]>) {
        let rows = Atomic<[NewsTestPostRow]>(value: [])
        return (NewsReaderPreparer(generation: Atomic(value: 0), makeRow: { entry, size in
            guard case let .post(post, _, _, _) = entry.content else { return NewsRow(size, stableId: entry.stableId) }
            let row = NewsTestPostRow(post, size: size, height: 200)
            _ = rows.modify { $0 + [row] }
            return row
        }), rows)
    }

    private func prepare(_ preparer: NewsReaderPreparer, _ entries: [NewsEntry], band: NewsReaderBand = NewsReaderBand(), width: CGFloat = 500) throws -> NewsReaderPrepared {
        try XCTUnwrap(preparer.prepare(entries, appearance: appearance, feed: 0, priority: NewsReaderPriority(), band: band, initialSize: CGSize(width: width, height: 0)))
    }

    private func built(_ prepared: NewsReaderPrepared) -> [String] {
        prepared.update.updated.compactMap { $0.1 as? NewsTestPostRow }.filter(\.hasPayload).map(\.post.identity)
    }
}
