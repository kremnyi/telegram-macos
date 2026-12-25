import AppWiring
import StoriesUI
import XCTest

final class StoriesWiringTests: XCTestCase {
    override func tearDown() {
        StoriesHooks.install(.placeholder)
        super.tearDown()
    }

    func testTheViewerAloneGetsItsHooksAndNothingForPostingOrEditing() {
        var hooks = StoriesHooks()
        StoriesWiring.installViewer(into: &hooks)
        XCTAssertNotNil(hooks.storyViewer)
        XCTAssertNotNil(hooks.storyViewers)
        XCTAssertNotNil(hooks.resolveStory)
        XCTAssertNil(hooks.storyPost)
        XCTAssertNil(hooks.storyEditor)
        XCTAssertNil(hooks.storyMedia)
    }

    func testTheEmojiRuleOfTheMacIsTheOneThatRunsInTheViewer() {
        var hooks = StoriesHooks()
        XCTAssertEqual(hooks.fixUndefinedEmojies("♥", []).text, "♥", "without the wiring the text stays as it is")
        StoriesWiring.installViewer(into: &hooks)
        XCTAssertEqual(hooks.fixUndefinedEmojies("♥", []).text, "❤️")
    }

    func testWhatAnAppSetBeforeStaysWhenTheViewerIsAdded() {
        var hooks = StoriesHooks()
        var closed = false
        hooks.closeStoryVideoRecorder = { closed = true }
        StoriesWiring.installViewer(into: &hooks)
        hooks.closeStoryVideoRecorder()
        XCTAssertTrue(closed)
    }

    func testInstallPutsTheViewerIntoTheSharedValue() {
        StoriesHooks.install(.placeholder)
        XCTAssertNil(StoriesHooks.shared.storyViewer)
        StoriesWiring.install()
        XCTAssertNotNil(StoriesHooks.shared.storyViewer)
        XCTAssertNil(StoriesHooks.shared.storyPost)
    }
}
