import ChatMessageContent
import Foundation
import Postbox
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramUtils

/// The hooks the story viewer needs, for every platform: they read the engine through the account's `loomAppData` and use no Mac class.
/// The Mac adds its own hooks (chat session, emoji, recording, posting) to the same value; where an app has none, the viewer's default does nothing.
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

    /// For apps that have no other story hooks: the viewer alone.
    public static func install() {
        var hooks = StoriesHooks()
        installViewer(into: &hooks)
        StoriesHooks.install(hooks)
    }
}
