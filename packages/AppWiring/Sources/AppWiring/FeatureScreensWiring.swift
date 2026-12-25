import FeatureScreensUI
import TelegramEngineBackend

enum FeatureScreensWiring {
    static func install() { CommunityLoomScreens.register() }
}

extension LoomAppDataAccountHooks {
    mutating func connectFeatureScreens(_ context: any AppAccountContext) {
        channelAdminHost = { [weak context] in context.map(ChannelAdminLoomScreens.host) }
        giveawayHost = { [weak context] in context.map(BoostLoomScreens.giveawayHost) }
    }
}
