import Foundation
import NewsRules
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import NewsFeed

enum NewsFeedFixtures {
    static let channel = channel(7)
    static let date: Int32 = 1_700_000_000

    static func channel(_ id: Int64, isMember: Bool = true, flags: TelegramChannelFlags = []) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: isMember ? .member : .left, info: .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    static func messageId(_ id: Int32, peer: Peer = channel) -> MessageId {
        MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id)
    }

    static func message(_ id: Int32, peer: Peer = channel, text: String? = nil, version: UInt32 = 0, media: [Media] = [], attributes: [MessageAttribute] = [], associatedMedia: [MediaId: Media] = [:]) -> Message {
        Message(stableId: UInt32(id), stableVersion: version, id: messageId(id, peer: peer), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: date - id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text ?? "Post \(id)", attributes: attributes, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: associatedMedia, associatedThreadInfo: nil, associatedStories: [:])
    }

    static func post(_ id: Int32, mode: NewsDisplayMode = .expanded) -> NewsPost {
        var post = post(message(id))
        post.displayMode = mode
        post.locksDisplayMode = true
        return post
    }

    static func post(_ message: Message, album: [Message] = [], recommendations: [EngineFeedRecommendation] = []) -> NewsPost {
        NewsPost(identity: "post\(message.id.id)", position: position(message.id), messageId: message.id, message: message, mediaMessage: nil, media: nil, peer: message.author ?? channel, albumMessages: album, recommendations: recommendations)
    }

    static func position(_ id: MessageId) -> EngineFeedPosition {
        EngineFeedPosition(date: date - id.id, peerId: id.peerId, id: id.id)
    }

    static func entry(_ ids: Int32..., peer: Peer = channel, groupingKey: Int64? = nil) -> EngineFeedEntry {
        let ids = ids.map { messageId($0, peer: peer) }
        return EngineFeedEntry(position: position(ids[0]), messageIds: ids, groupingKey: groupingKey)
    }

    static func photo(_ id: Int64) -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1280, height: 720), resource: EmptyMediaResource(), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    static func file(_ id: Int64, mimeType: String = "application/pdf", size: Int64? = nil, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: [])
    }

    static func video(_ id: Int64, _ attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        file(id, mimeType: "video/mp4", [.Video(duration: 4, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)] + attributes)
    }
}

final class NewsTestAppearance: NewsAppearance {
    func isSame(as other: any NewsAppearance) -> Bool {
        other === self
    }
}

final class NewsTestPostRow: NewsRow, NewsPostRow {
    let post: NewsPost
    let isLeaving: Bool
    let fixedHeight: CGFloat
    private(set) var hasPayload = false
    private(set) var siblings = 0

    init(_ post: NewsPost, size: CGSize, height: CGFloat = 100, isLeaving: Bool = false) {
        self.post = post
        self.isLeaving = isLeaving
        fixedHeight = height
        super.init(size, stableId: post.identity)
    }

    override func makeSize(_ width: CGFloat) -> Bool {
        hasPayload = true
        return super.makeSize(width)
    }

    override var height: CGFloat { fixedHeight }
    var fullHeightForReadMetrics: CGFloat { fixedHeight }

    func preparePayload(width: CGFloat) { hasPayload = true }
    func releasePayload() { hasPayload = false }

    func sibling(displaying mode: NewsDisplayMode) -> NewsTestPostRow {
        siblings += 1
        var post = post
        post.displayMode = mode
        return NewsTestPostRow(post, size: initialSize, height: fixedHeight)
    }

    func rangesForReadMetrics(top: CGFloat, bottom: CGFloat) -> [Range<CGFloat>] { [top ..< bottom] }

    func albumReadMetrics(viewport: CGRect) -> [MessageId: NewsAlbumReadGeometry] {
        var result: [MessageId: NewsAlbumReadGeometry] = [:]
        let part = fixedHeight / CGFloat(post.albumMessages.count)
        for (index, message) in post.albumMessages.enumerated() {
            var geometry = NewsAlbumReadGeometry()
            geometry.add(fullHeight: part, frame: CGRect(x: 0, y: CGFloat(index) * part, width: width, height: part), viewport: viewport)
            if geometry.isVisible { result[message.id] = geometry }
        }
        return result
    }
}

final class FakeNewsFeedService: NewsFeedService {
    var messages: [MessageId: Message] = [:]
    var peers: [PeerId: Peer] = [NewsFeedFixtures.channel.id: NewsFeedFixtures.channel]
    var hidden = Set<PeerId>()
    var found: [EngineFeedEntry]?
    private(set) var resolved: [[MessageId]] = []
    private(set) var metrics: [PeerId: [TelegramMessageReadMetric]] = [:]
    private(set) var events: [(messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?)] = []

    init(_ messages: [Message] = []) {
        for message in messages { self.messages[message.id] = message }
    }

    func makeForYouFeed() -> ForYouFeedContext { fatalError() }
    func makeAddedFeed() -> AddedFeedContext { fatalError() }

    func hidingHiddenChats(_ state: Signal<AddedFeedContext.State, NoError>) -> Signal<AddedFeedContext.State, NoError> {
        state |> map { [hidden] state in
            var state = state
            state.entries.removeAll { hidden.contains($0.peerId) }
            return state
        }
    }

    func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError> {
        resolved.append(ids)
        let messages = messages.filter { ids.contains($0.key) }
        return .single(NewsResolvedMessages(ids: ids, messages: messages, peers: peers))
    }

    func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> { .single(found) }
    func interestCategories() -> Signal<EngineInterestCategories?, NoError> { .never() }
    func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> { .never() }
    func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Bool, NoError> { .never() }

    func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32) {
        events.append((messageId, surface, attribution))
    }

    func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError> {
        self.metrics[peerId, default: []] += metrics
        return .complete()
    }

    func feedSettings() -> Signal<EngineFeedSettings?, NoError> { .never() }
    func refreshFeedSettings() {}
    func setSelectedTab(openAdded: Bool) {}
    func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError> { .never() }
    func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError> { .never() }
}
