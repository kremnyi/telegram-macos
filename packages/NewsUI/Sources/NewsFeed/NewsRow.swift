import Foundation
import Postbox

open class NewsRow {
    package let initialSize: NSSize
    package let stableId: AnyHashable
    package var index: Int = -1
    package private(set) var measured: CGFloat = 0

    package init(_ initialSize: NSSize, stableId: AnyHashable) {
        self.initialSize = initialSize
        self.stableId = stableId
    }

    package var width: CGFloat {
        return measured == 0 ? initialSize.width : measured
    }

    package var isMeasured: Bool {
        return measured != 0
    }

    @discardableResult
    open func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        measured = width
        return true
    }

    open var height: CGFloat {
        return 0
    }
}

package enum NewsFeedScroll {
    case keep
    case saveVisible
    case top
    case bottom(AnyHashable)

    package var keepsPosition: Bool {
        switch self {
        case .keep, .saveVisible:
            return true
        case .top, .bottom:
            return false
        }
    }
}

package struct NewsFeedUpdate {
    package let deleted: [Int]
    package let inserted: [(Int, NewsRow)]
    package let updated: [(Int, NewsRow)]
    package let scroll: NewsFeedScroll

    package init(deleted: [Int], inserted: [(Int, NewsRow)], updated: [(Int, NewsRow)], scroll: NewsFeedScroll) {
        self.deleted = deleted
        self.inserted = inserted
        self.updated = updated
        self.scroll = scroll
    }

    package var onlyUpdates: Bool { deleted.isEmpty && inserted.isEmpty }
    package var changesRows: Bool { !onlyUpdates || !updated.isEmpty }

    package func keepingScroll() -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: deleted, inserted: inserted, updated: updated, scroll: .keep)
    }
}

package protocol NewsPostRow: NewsRow {
    var post: NewsPost { get }
    var isLeaving: Bool { get }
    var hasPayload: Bool { get }
    var fullHeightForReadMetrics: CGFloat { get }
    func preparePayload(width: CGFloat)
    func releasePayload()
    func sibling(displaying mode: NewsDisplayMode) -> Self
    func rangesForReadMetrics(top: CGFloat, bottom: CGFloat) -> [Range<CGFloat>]
    func albumReadMetrics(viewport: CGRect) -> [MessageId: NewsAlbumReadGeometry]
}
