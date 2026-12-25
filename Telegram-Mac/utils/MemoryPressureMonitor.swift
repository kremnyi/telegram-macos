import Foundation
import PlatformServices
import TelegramContext
import TelegramTheme
import UniqueGiftBackground
import ModelPreviewUI
import ImageDecodeXPC
import StoriesUI
import GalleryUI
import AIAssistantUI

extension MemoryPressureMonitor {
    convenience init() {
        self.init(accounts: { appDelegate?.sharedApplicationContextValue?.sharedContext }, isOnScreen: {
            let application = Platform.current.application
            return !application.isHidden && (hasPictureInPicture || application.openWindows.contains {
                let state = application.windowState($0)
                return state.isOrderedIn && state.canBecomeMain && state.isVisible
            })
        }, purge: {
            purgeImageCachesForMemoryPressure()
            ImageDecodeClient.shared.purgeCache()
            purgeStoryImageCache()
            AIAssistantChats.releaseUnused()
            UniqueGiftBackgroundCache.shared.removeAll()
            UniqueGiftPatternGlyphs.shared.removeAll()
            ModelPreviewStore.shared.purge()
            URLCache.shared.removeAllCachedResponses()
        }, releaseUnused: {
            releaseUnusedBuiltinBackground()
            UniqueGiftPatternGlyphs.shared.removeAll()
            ModelPreviewStore.shared.purge()
            AIAssistantChats.releaseUnused()
        }, restore: restoreReleasedBuiltinBackground)
    }
}
