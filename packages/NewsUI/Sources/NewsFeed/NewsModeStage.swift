package enum NewsTab: Equatable {
    case recommended
    case added

    package var index: Int { self == .recommended ? 0 : 1 }
}

package struct NewsScopedPost: Equatable {
    package let scope: Int
    package let identity: String

    package init(scope: Int, identity: String) {
        self.scope = scope
        self.identity = identity
    }
}

package struct NewsModeStage: Equatable {
    package enum Phase: Equatable {
        case visible
        case remaining
    }

    package let id: Int
    package let tab: NewsTab
    package let visiblePostIds: Set<String>
    package let anchor: AnyHashable?
    package let previousMode: NewsDisplayMode
    package let previousOverrides: [Int: [String: NewsDisplayMode]]
    package let displayedModes: [Int: [String: NewsDisplayMode]]
    package var readyPostIds: [Int: Set<String>]
    package var remainingPosts: [NewsScopedPost]
    package var phase: Phase = .visible

    package init(id: Int, tab: NewsTab, visiblePostIds: Set<String>, anchor: AnyHashable?, previousMode: NewsDisplayMode, previousOverrides: [Int: [String: NewsDisplayMode]], displayedModes: [Int: [String: NewsDisplayMode]], readyPostIds: [Int: Set<String>], remainingPosts: [NewsScopedPost], phase: Phase = .visible) {
        self.id = id
        self.tab = tab
        self.visiblePostIds = visiblePostIds
        self.anchor = anchor
        self.previousMode = previousMode
        self.previousOverrides = previousOverrides
        self.displayedModes = displayedModes
        self.readyPostIds = readyPostIds
        self.remainingPosts = remainingPosts
        self.phase = phase
    }

    package mutating func advance() {
        phase = .remaining
        let count = min(24, remainingPosts.count)
        for post in remainingPosts.prefix(count) {
            readyPostIds[post.scope, default: []].insert(post.identity)
        }
        remainingPosts.removeFirst(count)
    }
}
