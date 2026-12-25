import ChatModeTypes
import InlineStickerLayer
import InlineStickers
import LocalAnimations
import LoomCore
import LottiePlayer
import SceneEffects
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramUtils

public func sceneEffectsHooks() -> SceneEffectsHooks {
    SceneEffectsHooks(
        customReactionFallbackData: {
            LocalAnimatedSticker.custom_reaction.data
        },
        loadCustomReactionFileAndAnimation: { context, fileId, size in
            context.inlinePacksContext.load(fileId: fileId) |> mapToSignal { file in
                if let file = file, let emoji = file.customEmojiText {
                    return context.reactions.stateValue
                    |> take(1) |> mapToSignal { value in
                        if let reaction = value?.reactions.first(where: { $0.value == .builtin(emoji) }) {
                            if let animation = reaction.aroundAnimation?._parse() {
                                return context.account.postbox.mediaBox.resourceData(animation.resource)
                                |> take(1)
                                |> map { data in
                                    if data.complete, let data = data.read() {
                                        return (file, LottieAnimation(compressed: data, key: .init(key: .bundle("_status_effect_\(animation.fileId.id)"), size: size, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd))
                                    } else {
                                        return (file, nil)
                                    }
                                }
                            }
                        }
                        return .single((file, nil))
                    }
                } else {
                    return .single((file, nil))
                }
            }
        },
        inlineStickerContent: { context, fileId, file in
            .init { size in
                let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, checkStatus: true)
                sticker.isPlayable = true
                return sticker
            }
        },
        isDefaultStatusesPack: { file in
            isDefaultStatusesPackId(file.emojiReference)
        }
    )
}
