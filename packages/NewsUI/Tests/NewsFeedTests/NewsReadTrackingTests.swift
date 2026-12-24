import Foundation
import PlatformServices
import Postbox
import TelegramCore
import XCTest
@testable import NewsFeed

final class NewsReadTrackingTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let window = FakeWindow()
    private let service = FakeNewsFeedService()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        windows.applicationIsActive = true
        Platform.install(Platform.headless(windows: windows))
        windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    func testAlbumMemberRangesUseOnlyVisibleParts() {
        let viewport = CGRect(x: 0, y: 75, width: 200, height: 100)
        var first = NewsAlbumReadGeometry()
        first.add(fullHeight: 120, frame: CGRect(x: 0, y: 40, width: 100, height: 50), viewport: viewport)
        first.add(fullHeight: 250, frame: CGRect(x: 0, y: 100, width: 100, height: 250), viewport: viewport)
        XCTAssertEqual(first.fullHeight, 370)
        XCTAssertEqual(first.visibleRanges, [35..<50, 120..<195])

        var second = NewsAlbumReadGeometry()
        second.add(fullHeight: 250, frame: CGRect(x: 220, y: 100, width: 100, height: 250), viewport: viewport)
        XCTAssertEqual(second.fullHeight, 250)
        XCTAssertFalse(second.isVisible)
    }

    func testEachReadPostIsReportedOnceToItsChannel() throws {
        let other = NewsFeedFixtures.channel(8)
        let recommendation = EngineFeedRecommendation(messageId: NewsFeedFixtures.messageId(1), id: 551, rank: 3)
        let first = row(NewsFeedFixtures.post(NewsFeedFixtures.message(1), recommendations: [recommendation]))
        let second = row(NewsFeedFixtures.post(NewsFeedFixtures.message(2, peer: other)))
        let leaving = row(NewsFeedFixtures.post(3), isLeaving: true)
        let below = row(NewsFeedFixtures.post(4))
        read([first, second, leaving, below], viewport: CGRect(x: 0, y: 50, width: 500, height: 200))
        XCTAssertEqual(service.metrics.mapValues { $0.map(\.messageId.id) }, [NewsFeedFixtures.channel.id: [1], other.id: [2]])
        let metric = try XCTUnwrap(service.metrics[NewsFeedFixtures.channel.id]?.first)
        XCTAssertEqual(metric.seenRangeRatio, 0.5, accuracy: 0.001)
        XCTAssertEqual(metric.heightToViewportRatio, 0.5, accuracy: 0.001)
        XCTAssertEqual(metric.attribution?.recommendation, recommendation)
        XCTAssertEqual(metric.surface, .added)
    }

    func testAnAlbumReportsTheMessagesInView() {
        let album = (1 ... 4).map { NewsFeedFixtures.message($0) }
        let post = row(NewsFeedFixtures.post(album[0], album: album), height: 400)
        read([post], viewport: CGRect(x: 0, y: 150, width: 500, height: 200))
        let metrics = (service.metrics[NewsFeedFixtures.channel.id] ?? []).sorted { $0.messageId < $1.messageId }
        XCTAssertEqual(metrics.map(\.messageId.id), [2, 3, 4])
        XCTAssertEqual(metrics.map(\.seenRangeRatio), [0.5, 1, 0.5])
    }

    func testACoveredWindowReportsNothing() {
        windows.update(window) { $0.isVisible = false }
        read([row(NewsFeedFixtures.post(1))], viewport: CGRect(x: 0, y: 0, width: 500, height: 200))
        XCTAssertTrue(service.metrics.isEmpty)
    }

    private func row(_ post: NewsPost, height: CGFloat = 100, isLeaving: Bool = false) -> NewsTestPostRow {
        let row = NewsTestPostRow(post, size: CGSize(width: 500, height: 200), height: height, isLeaving: isLeaving)
        _ = row.makeSize(500)
        return row
    }

    private func read(_ rows: [NewsTestPostRow], viewport: CGRect) {
        let tracking = NewsReadTracking(window: NewsWindowActivity(window), service: service, surface: .added)
        var top: CGFloat = 0
        let placed = rows.map { row -> (row: any NewsPostRow, frame: CGRect) in
            defer { top += row.height }
            return (row, CGRect(x: 0, y: top, width: row.width, height: row.height))
        }
        tracking.update(visible: { NewsVisiblePosts(viewport: viewport, posts: placed) }, activity: true)
        let shown = expectation(description: "shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shown.fulfill() }
        wait(for: [shown], timeout: 5)
        tracking.finish()
    }
}
