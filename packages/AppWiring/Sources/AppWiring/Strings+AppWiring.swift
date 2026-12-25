import Foundation
import Localization

enum L {
    enum chatReaction {
        static var starsDisabled: String { Localization.translate(key: "ChatReaction.StarsDisabled", hash: 0x08d664cd9b305e27) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }

    enum loomApps {
        static var allow: String { Localization.translate(key: "LoomApps.Allow", hash: 0x47794d772caa9f5a) }
        static func consentText(_ p1: String) -> String { Localization.translate(key: "LoomApps.ConsentText", hash: 0x4c2a07bb98ef3378, [p1]) }
        static func consentTitle(_ p1: String) -> String { Localization.translate(key: "LoomApps.ConsentTitle", hash: 0x0daf1db387741f84, [p1]) }
        static var empty: String { Localization.translate(key: "LoomApps.Empty", hash: 0x899e9942d8a0d8ea) }
        static var installDemo: String { Localization.translate(key: "LoomApps.InstallDemo", hash: 0x17a28916c963f885) }
        static var menu: String { Localization.translate(key: "LoomApps.Menu", hash: 0x46582e131ebf0fa4) }
        static var quitAll: String { Localization.translate(key: "LoomApps.QuitAll", hash: 0x2ca57d1b2008d398) }
        static var showFolder: String { Localization.translate(key: "LoomApps.ShowFolder", hash: 0xd60fa4c000f5ad9a) }
        static func writeTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomApps.WriteTitle", hash: 0xc73eba64900195a9, [p1, p2]) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum peerInfo {
        static var confirmClear: String { Localization.translate(key: "PeerInfo.Confirm.Clear", hash: 0xa31e99ee9dfc7abf) }
    }
}
