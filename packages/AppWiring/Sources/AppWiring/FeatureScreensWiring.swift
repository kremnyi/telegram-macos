import FeatureScreensUI
import TelegramEngineBackend

extension LoomAppDataAccountHooks {
    mutating func connectFeatureScreens(_ context: any AppAccountContext) {
        channelAdminHost = { [weak context] in context.map(ChannelAdminLoomScreens.host) }
    }
}
