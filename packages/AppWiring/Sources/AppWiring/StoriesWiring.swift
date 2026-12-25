import ChatHistoryModel
import ChatMessageContent
import Foundation
import InputDataUI
import LoomCore
import Postbox
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramTheme
import TelegramUtils
import WebAppUI

public enum StoriesWiring {
    public static func installViewer(into hooks: inout StoriesHooks) {
        hooks.storyViewers = { context, input in
            guard let context = context as? any AppAccountContext else { return nil }
            return context.loomAppData.storyViewers(peerId: input.peerId, story: input.story, isChannel: input.isChannel, premium: context.isPremium, timestamp: Int(context.timestamp), list: input.list, images: input.images, visible: input.visible, storyBlocks: { [weak context] in context?.storiesBlockedPeersContext }, name: { $0.compactDisplayTitle })
        }
        hooks.resolveStory = { ($0 as? any AppAccountContext)?.loomAppData.resolveStory($1) ?? .single(nil) }
        hooks.storyViewer = { context, state, dispatch in (context as? any AppAccountContext)?.loomAppData.storyViewer(state: state, dispatch: dispatch) }
        hooks.fixUndefinedEmojies = { text, entities in fixingUndefinedEmojies(text, entities: entities) }
        hooks.animatedEmojies = { context, emojis in context.diceCache.animatedEmojies(for: Set(emojis)) }
    }

    public static func install() {
        var hooks = StoriesHooks()
        installViewer(into: &hooks)
        installScreens(into: &hooks)
        StoriesHooks.install(hooks)
        StoriesLoomScreens.register()
        AppActions.register(.browserUploadStory) { context, input in
            let (source, botPeer, text, window) = input
            _ = (Sender.generateMedia(for: .init(path: source), account: context.account, isSecretRelated: false, isUniquelyReferencedTemporaryFile: false) |> deliverOnMainQueue).startStandalone(next: { media, _ in
                LoomScreens.present("stories.privacy", context: context, state: ["caption": .string(text ?? "")], native: ["post": StoryPostMedia(context: context, presentation: theme, reason: .upload(media, .init(botPeer)))], window: window)
            })
        }
    }
}
