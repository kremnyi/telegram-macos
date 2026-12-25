import Postbox
import Foundation
import TelegramContext
import TelegramCore
import TelegramUtils

public enum StoriesLoomScreens {
    /// What the viewer alone needs: opening the stories of a ring and loading their media ahead.
    public static func registerViewer() {
        AppActions.register(.featurePreloadStoryMedia) { context, info in
            preloadStoryMedia(context: context, info: info)
        }
        AppActions.register(.featureShowStories) { context, input in
            StoryViewerLoomLibrary.showStories(context: context, isHidden: input.1, initialId: input.0, singlePeer: input.2, analyticsContext: input.3)
        }
    }

    /// Opens the stories of one person, as a tap on the ring of the chat list does.
    public static func showStories(context: any AccountContextProtocol, peerId: PeerId, isHidden: Bool = false) {
        StoryViewerLoomLibrary.showStories(context: context, isHidden: isHidden, initialId: StoryInitialIndex(peerId: peerId, id: nil, messageId: nil), singlePeer: true, analyticsContext: nil)
    }

    public static func register() {
        registerViewer()
        AppActions.register(.featureShowStoryCreator) { context, input in
            showStoryCreator(context: context, window: input.0, source: input.1, sender: input.2)
        }
        AppActions.register(.featurePushArchivedStories) { context, _ in
            StoryMediaSession.push(context: context, peerId: context.peerId, standalone: true, isArchived: true)
        }
    }
}
