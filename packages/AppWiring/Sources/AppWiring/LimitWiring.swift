import ChannelSettingsUI
import PeerModerationUI
import PremiumUI

func installReportsAndLimits() {
    ReportAppActions.install()
    PremiumAppActions.installLimit()
    InactiveChannelsAppActions.install()
}
