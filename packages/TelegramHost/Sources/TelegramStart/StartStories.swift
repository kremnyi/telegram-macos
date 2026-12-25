import AppWiring
import Postbox
import StoriesUI
import TelegramContext

/// The story viewer: a ring in the chat list or at an avatar opens it. What the viewer asks of a Mac class (emoji panel, reactions list, recording, posting) has no answer here yet and does nothing;
/// the story creator and the archive are not registered: posting comes after the viewer.
enum StartStories {
    static func install() {
        StoriesWiring.install()
        StoriesLoomScreens.registerViewer()
    }

    /// For a run of the program that is told which person's stories to show (`--story`), without a tap on the ring.
    static func open(_ peerId: PeerId, context: any AccountContextProtocol) {
        StoriesLoomScreens.showStories(context: context, peerId: peerId)
    }
}
