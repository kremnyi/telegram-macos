import Postbox
import SwiftSignalKit
import TelegramCore
import NewsRules

package protocol NewsFeedService: AnyObject {
    func makeForYouFeed() -> ForYouFeedContext
    func makeAddedFeed() -> AddedFeedContext
    func hidingHiddenChats(_ state: Signal<AddedFeedContext.State, NoError>) -> Signal<AddedFeedContext.State, NoError>
    func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError>
    func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError>
    func interestCategories() -> Signal<EngineInterestCategories?, NoError>
    func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError>
    func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Bool, NoError>
    func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32)
    func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError>
    func feedSettings() -> Signal<EngineFeedSettings?, NoError>
    func refreshFeedSettings()
    func setSelectedTab(openAdded: Bool)
    func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError>
    func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError>
}

package final class EngineNewsFeedService: NewsFeedService {
    private let engine: TelegramEngine
    private let visibility: () -> Signal<(PeerId) -> Bool, NoError>

    package init(engine: TelegramEngine, visibility: @escaping () -> Signal<(PeerId) -> Bool, NoError>) {
        self.engine = engine
        self.visibility = visibility
    }

    package func makeForYouFeed() -> ForYouFeedContext {
        return self.engine.feed.forYouFeedContext(requestsHeld: false)
    }

    package func makeAddedFeed() -> AddedFeedContext {
        return self.engine.feed.addedFeedContext(filterId: 0, requestsHeld: false)
    }

    package func hidingHiddenChats(_ state: Signal<AddedFeedContext.State, NoError>) -> Signal<AddedFeedContext.State, NoError> {
        return combineLatest(state, self.visibility()) |> map { state, isVisible in
            var state = state
            state.entries = state.entries.filter { isVisible($0.peerId) }
            return state
        }
    }

    package func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError> {
        newsFeedMessages(engine: self.engine, ids: ids)
    }

    package func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> {
        return self.engine.feed.searchForYouPosts(query: query, limit: limit)
    }

    package func interestCategories() -> Signal<EngineInterestCategories?, NoError> {
        return self.engine.feed.interestCategories()
    }

    package func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> {
        return self.engine.feed.setInterestCategories(ids: ids)
        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
    }

    package func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Bool, NoError> {
        switch vote {
        case .like: return self.engine.feed.likePost(id: messageId)
        case .dislike: return self.engine.feed.dislikePost(id: messageId)
        }
    }

    package func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32) {
        self.engine.feed.reportEvent(peerId: messageId.peerId, messageId: messageId.id, action: action, surface: surface, attribution: attribution, durationMs: durationMs, eventTime: eventTime)
    }

    package func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError> {
        return self.engine.messages.reportPeerReadMetrics(peerId: peerId, metrics: metrics)
    }

    package func feedSettings() -> Signal<EngineFeedSettings?, NoError> {
        return self.engine.feed.settings()
    }

    package func refreshFeedSettings() {
        _ = self.engine.feed.refreshSettings().startStandalone()
    }

    package func setSelectedTab(openAdded: Bool) {
        _ = self.engine.feed.setSelectedTab(openAdded: openAdded).startStandalone()
    }

    package func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError> {
        self.engine.feed.translatePosts(ids: ids, toLanguage: toLanguage)
    }

    package func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError> {
        return self.engine.feed.setChannelHidden(peerId: peerId, hidden: hidden)
    }
}
