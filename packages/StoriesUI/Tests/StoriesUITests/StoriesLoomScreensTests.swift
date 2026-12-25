import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import TelegramContext
@testable import StoriesUI

final class StoriesLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featurePreloadStoryMedia)
        AppActions.unregister(.featureShowStoryCreator)
        AppActions.unregister(.featureShowStories)
        AppActions.unregister(.featurePushArchivedStories)
        super.tearDown()
    }

    func testTheViewerAloneRegistersNothingThatCreatesOrPosts() {
        StoriesLoomScreens.registerViewer()
        XCTAssertTrue(AppActions.isRegistered(.featureShowStories))
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertFalse(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertFalse(AppActions.isRegistered(.featurePushArchivedStories))
    }

    func testRegistersItsAppActions() {
        StoriesLoomScreens.register()
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStories))
        XCTAssertTrue(AppActions.isRegistered(.featurePushArchivedStories))
    }
}
