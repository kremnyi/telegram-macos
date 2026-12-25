import FeatureNavigation
import TelegramMedia
import ChatListUI
import FeatureScreensUI
import SwiftSignalKit
import TelegramCore
import EntertainmentUI

func installMediaRenderHooks() {
    MediaRenderHooks.install(MediaRenderHooks(interactiveSymbolData: { baseSymbol, synchronous in
        appDelegate?.currentApplicationContext?.context.diceCache.interactiveSymbolData(baseSymbol: baseSymbol, synchronous: synchronous) ?? .complete()
    }, presentStickerPreview: { source, window, context, initial, tracksPress in
        QuickPreviewPlayback.present(source, window: window, context: context, initial: initial, tracksPress: tracksPress)
    }, makeLottieRendererFromData: { data, fitz, maxSize in
        LottieRenderHooks.shared.makeRendererFromData(data, fitz, maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }))
}
