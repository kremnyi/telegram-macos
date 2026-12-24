import SwiftSignalKit
import TelegramCore

package enum NewsSearchResults: Equatable {
    case posts(query: String, posts: [NewsPost])
    case failed(query: String)

    package var query: String {
        switch self {
        case let .posts(query, _), let .failed(query):
            return query
        }
    }
}

package func newsSearchResults(service: any NewsFeedService, query: String, limit: Int32, delay interval: Double) -> Signal<NewsSearchResults, NoError> {
    return (Signal<[EngineFeedEntry]?, NoError>.complete()
    |> delay(interval, queue: .mainQueue())
    |> then(service.search(query: query, limit: limit)))
    |> mapToSignal { entries -> Signal<NewsSearchResults, NoError> in
        guard let entries else {
            return .single(.failed(query: query))
        }
        if entries.isEmpty {
            return .single(.posts(query: query, posts: []))
        }
        return newsSearchPosts(service: service, entries: entries)
        |> map { .posts(query: query, posts: $0) }
    }
}

package struct NewsSearchPresentation: Equatable {
    package var mode: NewsDisplayMode = .saved
    package var rowModes: [String: NewsDisplayMode] = [:]
    package var expandedText = Set<String>()
    package var scope = 2
    package var locksDisplayMode = false

    package init(mode: NewsDisplayMode = .saved, rowModes: [String: NewsDisplayMode] = [:], expandedText: Set<String> = [], scope: Int = 2, locksDisplayMode: Bool = false) {
        self.mode = mode
        self.rowModes = rowModes
        self.expandedText = expandedText
        self.scope = scope
        self.locksDisplayMode = locksDisplayMode
    }
}
