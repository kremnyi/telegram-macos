import Foundation
import LoomCore
import NewsRules
import Postbox
import TelegramCore

struct NewsPostFeedbackPanelId: Hashable {
    let post: String
}

package struct NewsPostRowFeedback: Equatable {
    package let swipes: Bool
    package let fading: Bool
    package let appearTime: Double?
    package var liked = false

    package init(swipes: Bool, fading: Bool, appearTime: Double?, liked: Bool = false) {
        self.swipes = swipes
        self.fading = fading
        self.appearTime = appearTime
        self.liked = liked
    }
}

package struct NewsEntry: Comparable {
    package enum Content: Equatable {
        case post(post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?)
        case feedback(post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?)
        case interests(categories: [EngineInterestCategory], selected: Set<Int32>, touched: Bool)
        case loading(fills: Bool)
        case empty(LoomRecord)
    }

    package static let loadingStableId: AnyHashable = "loading"
    package static let skeleton = [NewsEntry(index: 0, content: .loading(fills: true))]

    package let index: Int
    package let content: Content

    package init(index: Int, content: Content) {
        self.index = index
        self.content = content
    }

    package var stableId: AnyHashable {
        switch content {
        case let .post(post, _, _, _):
            return post.identity
        case let .feedback(post, _, _, _):
            return NewsPostFeedbackPanelId(post: post.identity)
        case .interests:
            return "interests"
        case .loading:
            return NewsEntry.loadingStableId
        case .empty:
            return "empty"
        }
    }

    package static func ==(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        lhs.content == rhs.content
    }

    package static func <(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        return lhs.index < rhs.index
    }
}

package protocol NewsAppearance: AnyObject {
    func isSame(as other: any NewsAppearance) -> Bool
}

package final class NewsAppearanceEntry: Equatable {
    package let entry: NewsEntry
    package let appearance: any NewsAppearance

    package init(entry: NewsEntry, appearance: any NewsAppearance) {
        self.entry = entry
        self.appearance = appearance
    }

    package static func == (lhs: NewsAppearanceEntry, rhs: NewsAppearanceEntry) -> Bool {
        lhs.entry == rhs.entry && lhs.appearance.isSame(as: rhs.appearance)
    }
}

package enum NewsScroll {
    case initial
    case keep
    case top
    case bottom(AnyHashable)
}

package func newsAddedScroll(_ feed: NewsAddedFeed?, readMark: EngineFeedPosition?) -> NewsScroll {
    guard let feed, feed.state.windowAnchor == .readMark, let post = newsAddedFirstUnreadPost(feed.posts, readMark: readMark) else {
        return .top
    }
    return .bottom(post.identity)
}

func newsBaseIdentity(_ stableId: AnyHashable) -> AnyHashable {
    if let panelId = stableId.base as? NewsPostFeedbackPanelId {
        return AnyHashable(panelId.post)
    }
    return stableId
}

package func newsFeedScroll(_ scroll: NewsScroll, leftIds: [AnyHashable], rightIds: [AnyHashable], preservesPrepends: Bool) -> NewsFeedScroll {
    switch scroll {
    case .initial:
        return .keep
    case .top:
        return .top
    case let .bottom(stableId):
        return .bottom(stableId)
    case .keep:
        let common = Set(leftIds).intersection(rightIds)
        let keepsOrder = leftIds.filter { common.contains($0) } == rightIds.filter { common.contains($0) }
        let prepended = (rightIds.firstIndex(where: { common.contains($0) }) ?? 0) > 0
        return (!keepsOrder || prepended) && preservesPrepends ? .saveVisible : .keep
    }
}

private let newsFarRowScreens: CGFloat = 6

private func newsScrollStartsAtTop(_ scroll: NewsScroll) -> Bool {
    switch scroll {
    case .initial, .top:
        return true
    case .keep, .bottom:
        return false
    }
}

package func newsTransition(left: [NewsAppearanceEntry], right: [NewsAppearanceEntry], initialSize: NSSize, makeRow: (NewsEntry, NSSize) -> NewsRow, scroll: NewsScroll, preservesPrepends: Bool, releasesFar: Bool = true) -> NewsFeedUpdate {
    let diff = newsStableDiff(left: left, right: right, id: { $0.entry.stableId })
    func measuredRow(_ entry: NewsAppearanceEntry) -> NewsRow {
        let row = makeRow(entry.entry, initialSize)
        _ = row.makeSize(initialSize.width)
        return row
    }
    let releasesFarRows = releasesFar && left.isEmpty && initialSize.height > 0 && newsScrollStartsAtTop(scroll)
    var rowTop: CGFloat = 0
    let inserted = diff.inserted.map { entry -> (Int, NewsRow) in
        let row = measuredRow(entry.1)
        if releasesFarRows, rowTop > initialSize.height * newsFarRowScreens, let post = row as? any NewsPostRow {
            post.releasePayload()
        }
        rowTop += row.height
        return (entry.0, row)
    }
    let updated = diff.updated.map { ($0.0, measuredRow($0.1)) }
    var leftIds: [AnyHashable] = []
    var rightIds: [AnyHashable] = []
    if case .keep = scroll {
        leftIds = left.map { newsBaseIdentity($0.entry.stableId) }
        rightIds = right.map { newsBaseIdentity($0.entry.stableId) }
    }
    let feedScroll = newsFeedScroll(scroll, leftIds: leftIds, rightIds: rightIds, preservesPrepends: preservesPrepends)
    return NewsFeedUpdate(deleted: diff.deleted, inserted: inserted, updated: updated, scroll: feedScroll)
}
