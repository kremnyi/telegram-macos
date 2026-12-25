import Foundation
import Localization

enum L {
    enum chatReaction {
        static var starsDisabled: String { Localization.translate(key: "ChatReaction.StarsDisabled", hash: 0x08d664cd9b305e27) }
    }

    enum crashReport {
        static func caption(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CrashReport.Caption", hash: 0xb5fbe224d4939d82, [p1, p2, p3]) }
        static var cardInfo: String { Localization.translate(key: "CrashReport.CardInfo", hash: 0x52a554764d3de0ae) }
        static var cardTitle: String { Localization.translate(key: "CrashReport.CardTitle", hash: 0x28f8b6ee6d9838e3) }
        static func cardTitleTimes(_ p1: Int) -> String { Localization.translate(key: "CrashReport.CardTitleTimes_other", pluralHashes: .init(zeroHolder: 0x87641bf879150e2e, zero: 0xa4b6ccaec6471e5a, one: 0x594e7057a723364c, two: 0x648dccb2fe1d9e0c, few: 0xb54a9507e8b998ac, many: 0x9fb19367467dd304, other: 0xc0421287b2e34153), [p1]) }
        static func couldNotOpenBot(_ p1: String) -> String { Localization.translate(key: "CrashReport.CouldNotOpenBot", hash: 0xc1de36c5475ae669, [p1]) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }

    enum peerInfo {
        static var confirmClear: String { Localization.translate(key: "PeerInfo.Confirm.Clear", hash: 0xa31e99ee9dfc7abf) }
    }
}
