import XCTest
@testable import NewsFeed

final class NewsModeStageTests: XCTestCase {
    func testTheRemainingPostsAreReadyInBatches() {
        let posts = (0 ..< 30).map { NewsScopedPost(scope: $0 % 2, identity: "post\($0)") }
        var stage = NewsModeStage(id: 1, tab: .added, visiblePostIds: ["seen"], anchor: "seen", previousMode: .compact, previousOverrides: [:], displayedModes: [:], readyPostIds: [1: ["seen"]], remainingPosts: posts)
        XCTAssertEqual(stage.phase, .visible)
        stage.advance()
        XCTAssertEqual(stage.phase, .remaining)
        XCTAssertEqual(stage.remainingPosts, Array(posts.suffix(6)))
        XCTAssertEqual(stage.readyPostIds.mapValues(\.count), [0: 12, 1: 13])
        XCTAssertEqual(stage.readyPostIds[1]?.contains("seen"), true)
        stage.advance()
        XCTAssertTrue(stage.remainingPosts.isEmpty)
        XCTAssertEqual(stage.readyPostIds.mapValues(\.count), [0: 15, 1: 16])
        stage.advance()
        XCTAssertTrue(stage.remainingPosts.isEmpty)
    }
}
