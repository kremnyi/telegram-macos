import Foundation
import FoundationUtils
import SwiftSignalKit
import TelegramTheme
import TelegramUtils

struct NewsSearchItems {
    let items: [NewsRow]
    let scrollsToTop: Bool
}

func newsSearchItems(results: Signal<NewsSearchResults?, NoError>, presentation: Signal<NewsSearchPresentation, NoError>, initialSize: Atomic<NSSize>, makeRow: @escaping (NewsEntry, NSSize) -> NewsRow) -> Signal<NewsSearchItems, NoError> {
    let previous = Atomic<[AnyHashable: (entry: AppearanceWrapperEntry<NewsEntry>, item: NewsRow)]>(value: [:])
    let previousQuery = Atomic<String?>(value: nil)

    return combineLatest(queue: prepareQueue, results, appearanceSignal, presentation)
    |> map { results, appearance, presentation -> NewsSearchItems in
        let cache = previous.with { $0 }
        var next: [AnyHashable: (entry: AppearanceWrapperEntry<NewsEntry>, item: NewsRow)] = [:]
        var items: [NewsRow] = []
        guard case let .posts(query, posts)? = results else {
            _ = previous.swap([:])
            _ = previousQuery.swap(results?.query)
            return NewsSearchItems(items: [], scrollsToTop: false)
        }
        let plan = NewsFeedRowsPresentation.search(posts, presentation: presentation, query: query, previousQuery: previousQuery.swap(query))
        for row in plan["rows"]?.asList ?? [] {
            guard case let .record(fields) = row, let index = fields["index"]?.asInt, posts.indices.contains(index) else { continue }
            var post = posts[index]
            post.presentationScope = fields["scope"]?.asInt ?? post.presentationScope
            post.surface = .search
            post.searchQuery = fields["query"]?.asString
            post.displayMode = fields["mode"]?.asInt.flatMap(NewsDisplayMode.init(rawValue:)) ?? post.displayMode
            post.locksDisplayMode = fields["locked"]?.isTruthy == true
            post.isTextExpanded = fields["expanded"]?.isTruthy == true
            let entry = NewsEntry(index: index, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil))
            let wrapped = AppearanceWrapperEntry(entry: entry, appearance: appearance)
            let item: NewsRow
            if let cached = cache[entry.stableId], cached.entry == wrapped {
                item = cached.item
            } else {
                item = makeRow(entry, initialSize.with { $0 })
            }
            next[entry.stableId] = (wrapped, item)
            items.append(item)
        }
        _ = previous.swap(next)
        return NewsSearchItems(items: items, scrollsToTop: plan["scrollToTop"]?.isTruthy == true)
    }
    |> deliverOnMainQueue
}
