import AppWiring
import StoriesUI

/// The story viewer: a ring in the chat list or at an avatar opens it. What the viewer asks of a Mac class (reply bar, emoji, reactions list, recording) has no answer here yet and does nothing;
/// the story creator and the archive are not registered: posting comes after the viewer.
enum StartStories {
    static func install() {
        StoriesWiring.install()
        StoriesLoomScreens.registerViewer()
    }
}
