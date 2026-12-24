import Foundation
import FoundationUtils
import Postbox
import SwiftSignalKit
import TelegramCore

package struct NewsPost: Equatable {
    package let identity: String
    package let position: EngineFeedPosition
    package let messageId: MessageId
    package let message: Message
    package let mediaMessage: Message?
    package let media: Media?
    package let peer: Peer
    package var albumMessages: [Message] = []
    package var recommendations: [EngineFeedRecommendation] = []
    package var surface: EngineFeedSurface = .feed

    package func recommendation(for messageId: MessageId) -> EngineFeedRecommendation? {
        return recommendations.first(where: { $0.messageId == messageId })
    }

    package func attribution(for messageId: MessageId) -> EngineFeedAttribution? {
        return recommendation(for: messageId).map { EngineFeedAttribution(recommendation: $0, role: .preview) }
    }

    package func report(_ action: EngineFeedAction, service: any NewsFeedService, messageId: MessageId? = nil, durationMs: Int32? = nil, eventTime: Int32 = Int32(clamping: Int64(Date().timeIntervalSince1970))) {
        let id = messageId ?? self.messageId
        service.reportEvent(action, messageId: id, surface: surface, attribution: attribution(for: id), durationMs: durationMs, eventTime: eventTime)
    }
    package var displayMode: NewsDisplayMode = .compact
    package var isTextExpanded = false
    package var translateTo: String?
    package var translating = false
    package var animatesPresentation = true
    package var presentationScope = 0
    package var locksDisplayMode = false
    package var searchQuery: String?

    package var isReaderPresentation: Bool {
        locksDisplayMode && displayMode == .expanded
    }

    package var galleryItems: [(Message, Media)] {
        (albumMessages.isEmpty ? [message] : albumMessages).flatMap { message -> [(Message, Media)] in
            guard !message.containsSecretMedia, message.paidContent == nil, !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) else { return [] }
            return message.media.compactMap { media in
                if let image = media as? TelegramMediaImage, !image.representations.isEmpty { return (message, media) }
                if let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo, !file.isAnimated, !file.isSticker { return (message, media) }
                return nil
            }
        }
    }

    package var timestamp: Int32 {
        return position.date
    }

    package var isInNews: Bool {
        (peer as? TelegramChannel)?.flags.contains(.isInNews) == true
    }

    package var isJoined: Bool {
        if let channel = peer as? TelegramChannel, case .member = channel.participationStatus {
            return true
        }
        return false
    }

    package static func ==(lhs: NewsPost, rhs: NewsPost) -> Bool {
        guard lhs.displayMode == rhs.displayMode, lhs.locksDisplayMode == rhs.locksDisplayMode, lhs.isTextExpanded == rhs.isTextExpanded,
              lhs.translateTo == rhs.translateTo, lhs.translating == rhs.translating, lhs.recommendations == rhs.recommendations, lhs.surface == rhs.surface,
              lhs.albumMessages.elementsEqual(rhs.albumMessages, by: isSameVersion),
              lhs.identity == rhs.identity, lhs.position == rhs.position, lhs.messageId == rhs.messageId,
              isSameVersion(lhs.message, rhs.message), isSameVersion(lhs.mediaMessage, rhs.mediaMessage) else { return false }
        if let lhsMedia = lhs.media, let rhsMedia = rhs.media {
            guard lhsMedia.isEqual(to: rhsMedia) else { return false }
        } else if (lhs.media == nil) != (rhs.media == nil) {
            return false
        }
        return lhs.peer.isEqual(rhs.peer)
    }

    private static func isSameVersion(_ lhs: Message?, _ rhs: Message?) -> Bool {
        lhs?.id == rhs?.id && lhs?.stableVersion == rhs?.stableVersion
    }
}

package enum NewsFeedItem: Equatable {
    case post(NewsPost)
    case interests

    package var post: NewsPost? {
        if case let .post(post) = self { return post }
        return nil
    }
}

package struct NewsForYouFeed: Equatable {
    package var state: ForYouFeedContext.State
    package var readingHead: Bool
    package var items: [NewsFeedItem]

    package var hasPosts: Bool {
        return items.contains { $0.post != nil }
    }
}

package func newsForYouLoadsAfterRefresh(wasRefreshing: Bool, isRefreshing: Bool, isLoadingMore: Bool, hasPosts: Bool, hasError: Bool, isExhausted: Bool) -> Bool {
    return wasRefreshing && !isRefreshing && !isLoadingMore && !hasPosts && !hasError && !isExhausted
}

package struct NewsAddedFeed: Equatable {
    package var state: AddedFeedContext.State
    package var posts: [NewsPost]
    package var isResolved: Bool
}

func newsPreviewMedia(_ message: Message) -> Media? {
    if message.containsSecretMedia {
        return nil
    }
    if message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) {
        return nil
    }
    for media in message.media {
        if let image = media as? TelegramMediaImage, largestImageRepresentation(image.representations) != nil {
            return image
        }
        if let file = media as? TelegramMediaFile, file.isVideo, !file.isSticker, !file.isAnimatedSticker, !file.isVideoSticker, file.dimensions != nil {
            return file
        }
    }
    return nil
}

private func newsPreview(_ messages: [Message]) -> (message: Message, media: Media)? {
    for message in messages {
        if let media = newsPreviewMedia(message) { return (message, media) }
    }
    return nil
}

private func newsPost(entry: EngineFeedEntry, resolved: NewsResolvedMessages) -> NewsPost? {
    let items = entry.messageIds.compactMap { resolved.messages[$0] }
    guard let first = items.first, let peer = resolved.peers[entry.peerId] ?? first.peers[first.id.peerId] ?? first.author else {
        return nil
    }
    if items.contains(where: { $0.media.contains(where: { $0 is TelegramMediaAction }) }) {
        return nil
    }
    let textMessage = items.first(where: { !$0.text.isEmpty }) ?? first
    let preview = newsPreview(items)
    return NewsPost(identity: newsPostIdentity(entry), position: entry.position, messageId: first.id, message: textMessage, mediaMessage: preview?.message, media: preview?.media, peer: peer, albumMessages: items, recommendations: entry.recommendations ?? [])
}

package func newsPosts(_ entries: [EngineFeedEntry], resolved: NewsResolvedMessages) -> [NewsPost] {
    var identities = Set<String>()
    return entries.compactMap { entry in
        guard let post = newsPost(entry: entry, resolved: resolved), identities.insert(post.identity).inserted else { return nil }
        return post
    }
}

private func newsResolvedMessages(service: any NewsFeedService, ids: Signal<[MessageId], NoError>) -> Signal<NewsResolvedMessages, NoError> {
    return ids
    |> distinctUntilChanged
    |> mapToSignal { service.resolveMessages(ids: $0) }
}

private func newsForYouMessageIds(_ items: [EngineForYouItem]) -> [[MessageId]] {
    items.compactMap { item in
        guard case let .post(entry) = item else { return nil }
        return entry.messageIds
    }
}

package func newsForYouFeed(service: any NewsFeedService, state: Signal<ForYouFeedContext.State, NoError>, firstRead: Bool) -> Signal<NewsForYouFeed, NoError> {
    let initial = Atomic(value: firstRead)
    let messages = state |> map { newsForYouMessageIds($0.items) } |> distinctUntilChanged
    |> mapToSignal { groups -> Signal<([[MessageId]], NewsResolvedMessages), NoError> in
        let whole = service.resolveMessages(ids: groups.flatMap { $0 })
        guard !groups.isEmpty, initial.swap(false), groups.count > 20 else { return whole |> map { (groups, $0) } }
        let head = service.resolveMessages(ids: groups.prefix(20).flatMap { $0 }) |> take(1)
        return head |> then(whole) |> map { (groups, $0) }
    }
    return combineLatest(state, messages)
    |> filter { state, loaded in newsForYouMessageIds(state.items) == loaded.0 }
    |> deliverOn(prepareQueue)
    |> map { state, loaded -> NewsForYouFeed in
        let (groups, resolved) = loaded
        var items: [NewsFeedItem] = []
        var identities = Set<String>()
        var hasInterests = false
        for item in state.items {
            switch item {
            case let .post(entry):
                if let post = newsPost(entry: entry, resolved: resolved), identities.insert(post.identity).inserted {
                    items.append(.post(post))
                }
            case .interests:
                if !hasInterests {
                    hasInterests = true
                    items.append(.interests)
                }
            }
        }
        if !hasInterests {
            items.insert(.interests, at: 0)
        }
        return NewsForYouFeed(state: state, readingHead: resolved.ids.count < groups.joined().count, items: items)
    }
}

package func newsAddedFeed(service: any NewsFeedService, state: Signal<AddedFeedContext.State, NoError>) -> Signal<NewsAddedFeed, NoError> {
    let state = service.hidingHiddenChats(state)
    let ids = state
    |> map { state -> [MessageId] in
        return state.entries.flatMap { $0.messageIds }
    }
    return combineLatest(state, newsResolvedMessages(service: service, ids: ids))
    |> deliverOn(prepareQueue)
    |> map { state, resolved -> NewsAddedFeed in
        let posts = newsPosts(state.entries, resolved: resolved)
        let isResolved = state.entries.flatMap { $0.messageIds } == resolved.ids
        return NewsAddedFeed(state: state, posts: posts, isResolved: isResolved)
    }
}

func newsSearchPosts(service: any NewsFeedService, entries: [EngineFeedEntry]) -> Signal<[NewsPost], NoError> {
    return newsResolvedMessages(service: service, ids: .single(entries.flatMap { $0.messageIds }))
    |> map { newsPosts(entries, resolved: $0) }
}

func newsAddedFirstUnreadPost(_ posts: [NewsPost], readMark: EngineFeedPosition?) -> NewsPost? {
    guard let readMark = readMark else {
        return nil
    }
    let unread = posts.prefix(while: { $0.position > readMark })
    return unread.last
}
