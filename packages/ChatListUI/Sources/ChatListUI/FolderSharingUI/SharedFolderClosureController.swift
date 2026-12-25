import FeatureNavigation
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class SharedFolderBinding: LoomBoundLibrary {
    public var managesLinks: Bool { content.inviteLinks != nil }
    public let content: JoinCloudFolderMode
    public let peers: [PeerId]
    public let changes: ValuePromise<[ExportedChatFolderLink]>
    private var links: [ExportedChatFolderLink] {
        didSet { changes.set(links) }
    }

    private let context: any AccountContextProtocol

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let content: JoinCloudFolderMode = arguments.native("content") else { return nil }
        (self.context, self.content) = (context, content)
        peers = content.peers.map(\.id)
        links = content.inviteLinks ?? []
        changes = ValuePromise(links, ignoreRepeated: true)
    }

    public func link(_ id: String) -> ExportedChatFolderLink? {
        links.first { $0.slug == id }
    }

    public func change(_ old: String?, _ replacement: ExportedChatFolderLink?) {
        if let old, let index = links.firstIndex(where: { $0.slug == old }) {
            links.replaceSubrange(index...index, with: [replacement].compactMap { $0 })
        } else if old == nil, let replacement {
            links.append(replacement)
        }
    }

    public func limits(_ deleting: [String]) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
        guard case let .sharedLinks(filter, _) = content else { return .never() }
        let context = context, limits = context.premiumLimits, isPremium = context.isPremium, count = links.filter { !deleting.contains($0.slug) }.count
        return chatListFilterPreferences(engine: context.engine) |> take(1) |> map {
            folderSharingLimits(folders: $0.list, current: filter, links: count, isPremium: isPremium, foldersLimit: isPremium ? limits.communities_joined_limit_premium : limits.communities_joined_limit_default,
                                linksLimit: isPremium ? limits.community_invites_limit_premium : limits.community_invites_limit_default)
        }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.update(content.peers)
        screen.images = avatars
        let mode: String
        var filter: ChatListFilter?
        switch content {
        case .join: mode = "join"
        case .joinChats: mode = "updates"
        case let .remove(value, _, _): mode = "remove"; filter = value
        case let .sharedLinks(value, _): mode = "links"; filter = value
        }
        let joined = content.alreadyMemberPeerIds
        screen.state["folder"] = [
            "mode": .string(mode), "name": filter != nil && filter?.data == nil ? .null : .string(content.title),
            "localFilterId": content.localFilterId.map { .int(Int($0)) } ?? .null,
            "hasSharedLinks": .bool(filter?.data?.hasSharedLinks == true),
            "defaultSelection": content.initialSelection.map { .list($0.map { .string(String($0.toInt64())) }) } ?? .null,
            "nameEmoji": .list(content.titleEntities.compactMap { entity -> Value? in
                guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
                return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "emoji": .string(String(fileId))]
            }),
            "peers": .list(content.peers.map { peer in
                ["id": .string(String(peer.id.toInt64())), "title": .string(FeaturePeerAvatars.peerDisplayTitle(peer)),
                 "joined": .bool(joined.contains(peer.id)), "isChannel": .bool(peer.isChannel), "isForum": .bool(peer.isForum)]
            })
        ]
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self] value in
            guard let self, let args = value.asList, args.count == 2 else { return }
            switch args[0].text {
            case "navigate":
                if let id = args[1].asInt.flatMap(Int32.init(exactly:)) { context.selectChatFilter(id) }
            case "limit":
                switch args[1].text {
                case "folders": AppActions.perform(.featureShowPremiumLimit, context, (.folders, nil))
                case "sharedFolders": AppActions.perform(.featureShowPremiumLimit, context, (.sharedFolders, nil))
                case "sharedInvites": AppActions.perform(.featureShowPremiumLimit, context, (.sharedInvites, nil))
                case "channels": AppActions.perform(.featureShowPremiumLimit, context, (.channels, nil))
                case "inactiveChannels": AppActions.perform(.featureShowInactiveChannels, context, (.join, nil))
                default: break
                }
            case "open":
                guard case let .sharedLinks(filter, _) = content, filter.data != nil else { return }
                let link = self.link(args[1].text)
                guard args[1] == .null || link != nil else { return }
                LoomScreens.present("folder.sharelink", context: context, native: ["filter": filter, "link": link as Any, "updated": { [weak self] (old: ExportedChatFolderLink, new: ExportedChatFolderLink?) in
                    self?.change(old.slug, new)
                }])
            default: break
            }
        }
    }
}

func folderSharingLimits(folders: [ChatListFilter], current: ChatListFilter, links: Int, isPremium: Bool, foldersLimit: Int, linksLimit: Int) -> (limitFilters: Bool, limitInvites: Bool) {
    let sharedCount = (current.data?.isShared == true && current.data?.hasSharedLinks == true) ? 0 : folders.filter { $0.data?.isShared == true }.count
    let limitFilters = sharedCount >= foldersLimit
    return (limitFilters, (!isPremium || !limitFilters) && links >= linksLimit)
}
