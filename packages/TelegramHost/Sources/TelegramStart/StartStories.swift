import AppWiring
import Postbox
import StoriesUI
import TelegramContext

enum StartStories {
    static func install() {
        StoriesWiring.install()
    }

    static func open(_ peerId: PeerId, context: any AccountContextProtocol) {
        StoriesLoomScreens.showStories(context: context, peerId: peerId)
    }
}
