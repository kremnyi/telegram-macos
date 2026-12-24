import Foundation
import ChatModeTypes
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import InlineStickerLayer
import LoomUI
import LoomCore
import InputDataUI

extension NewsCompactText {
    var value: Value {
        .record(["text": .string(text), "entities": LoomInputRichText.displayRecords(entities),
                 "matches": .list(matches.map { .record(["offset": .int($0.location), "length": .int($0.length)]) })])
    }
}

enum NewsPostSwipeAction {
    case interesting
    case notInterested
}

private final class NewsReadMetricsLayout {
    let layout: NewsExpandedPostLayout

    init(_ layout: NewsExpandedPostLayout) {
        self.layout = layout
    }
}

final class NewsPostRowItem: NewsRow, NewsPostRow {
    static let freshDuration: Double = 5.6
    static let landingDuration: Double = 1.4
    static let avatarSize: CGFloat = 18
    let compactLayout = NewsRowMeasurement.compactLayout(header: max(NewsPostRowItem.avatarSize, NewsPostRowItem.compactNameHeight), line: NewsPostRowItem.compactNameHeight)
    static let compactNameHeight: CGFloat = LoomCoreTextBackend.Label("Wg", font: .medium(.text)).layout(width: 1000, lineLimit: 1)?.size.height ?? 16

    let context: any AccountContextProtocol
    let post: NewsPost
    let nameText: String
    private var compactBodyStorage: NewsCompactBodyContent?
    private var cachedCompactBody: NewsCompactBodyContent? {
        payloadLock.lock()
        defer { payloadLock.unlock() }
        return compactBodyStorage
    }

    var compactBody: NewsCompactBodyContent {
        if let cached = cachedCompactBody {
            return cached
        }
        let built = NewsPostRowItem.makeCompactBody(post)
        payloadLock.lock()
        defer { payloadLock.unlock() }
        let body = compactBodyStorage ?? built
        compactBodyStorage = body
        return body
    }
    let isActive: Bool
    let usesSelectedForeground: Bool
    let hidesSeparator: Bool
    let arguments: NewsArguments
    let feedback: NewsPostRowFeedback?
    let badgePeer: Peer
    var galleryOffset: CGFloat = 0
    private var measuredHeight: CGFloat = 24
    private var measuredWidth: CGFloat?
    private var measuredReadLayout: NewsReadMetricsLayout?
    private let payloadLock = NSLock()
    private var payload: NewsPostRowPayload?
    private(set) var headerHeight: CGFloat = NewsPostRowItem.avatarSize
    private(set) var compactTextSize: CGSize = .zero
    private(set) var galleryBand: (top: CGFloat, height: CGFloat) = (0, 0)

    var currentPayload: NewsPostRowPayload? {
        payloadLock.lock()
        defer { payloadLock.unlock() }
        return payload
    }

    var hasPayload: Bool {
        currentPayload != nil
    }

    var payloadWidth: CGFloat? {
        payloadLock.lock()
        defer { payloadLock.unlock() }
        return measuredWidth
    }

    var expandedLayout: NewsExpandedPostLayout? { currentPayload?.expandedLayout }
    var isExpanded: Bool { post.displayMode == .expanded }
    var isReader: Bool { isExpanded && post.locksDisplayMode }

    private init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments, badgePeer: Peer, name: String, body: NewsCompactBodyContent?) {
        self.context = context
        self.post = post
        self.isActive = isActive
        self.hidesSeparator = hidesSeparator
        self.feedback = feedback
        self.arguments = arguments
        self.badgePeer = badgePeer
        self.usesSelectedForeground = NewsPostRowItem.usesSelectedForeground(isActive: isActive, post: post)
        self.nameText = name
        self.compactBodyStorage = body
        super.init(initialSize, stableId: stableId)
    }

    convenience init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments) {
        let badgePeer: Peer
        if let channel = post.peer as? TelegramChannel, channel.emojiStatus != nil {
            badgePeer = channel.withUpdatedEmojiStatus(nil)
        } else {
            badgePeer = post.peer
        }
        let name = post.peer.displayTitle
        let body = post.displayMode == .expanded ? nil : NewsPostRowItem.makeCompactBody(post)
        self.init(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments, badgePeer: badgePeer, name: name, body: body)
    }

    private static func makeCompactBody(_ post: NewsPost) -> NewsCompactBodyContent {
        NewsCompactBodyContent(text: newsCompactText(post, serviceText: { pullText(from: $0, mediaViewType: .text).string as String }, dateText: { formatDateTimeEntity(format: $0, date: $1) }))
    }

    private static func usesSelectedForeground(isActive: Bool, post: NewsPost) -> Bool {
        isActive && post.displayMode == .compact
    }

    func sibling(displaying mode: NewsDisplayMode) -> NewsPostRowItem {
        var post = self.post
        post.displayMode = mode
        guard NewsPostRowItem.usesSelectedForeground(isActive: isActive, post: post) == usesSelectedForeground else {
            return NewsPostRowItem(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments)
        }
        return NewsPostRowItem(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments, badgePeer: badgePeer, name: nameText, body: cachedCompactBody)
    }

    var hasThumbnail: Bool {
        return post.media != nil && post.mediaMessage != nil
    }

    var swipes: Bool {
        return feedback?.swipes == true
    }

    var isLeaving: Bool {
        return feedback?.swipes == false
    }

    func perform(_ action: NewsPostSwipeAction) {
        guard swipes else {
            return
        }
        arguments.swipeAction(post, action)
    }

    var statusSize: NSSize? {
        return PremiumStatusControl.controlSize(badgePeer, false, left: false)
    }

    var link: String? {
        guard let username = post.peer.addressName, !username.isEmpty else {
            return nil
        }
        return "\(context.meUrlPrefix)\(username)/\(post.messageId.id)"
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        guard measuredWidth != width else { return true }
        if NewsFeedTrace.enabled, Thread.isMainThread {
            NewsFeedTrace.log("row measure main \(post.identity) from \(measuredWidth.map { "\($0)" } ?? "none") to \(width) reader \(isReader) expanded \(isExpanded)")
        }
        preparePayload(width: width)
        return true
    }

    func makePayload(width: CGFloat) -> NewsPostRowPayload {
        let sizeStarted = ProcessInfo.processInfo.systemUptime
        var expandedLayout: NewsExpandedPostLayout?
        let height: CGFloat
        let nameHeight: CGFloat
        let compactTextSize: CGSize
        if isExpanded {
            let layoutStarted = ProcessInfo.processInfo.systemUptime
            let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
            let layoutEnded = ProcessInfo.processInfo.systemUptime
            if NewsFeedTrace.enabled, layoutEnded - sizeStarted > NewsPostContentCache.slowContent {
                NewsFeedTrace.log("row slow \(post.identity) main \(Thread.isMainThread) compact \(NewsFeedTrace.ms(from: sizeStarted, to: layoutStarted)) ms expanded \(NewsFeedTrace.ms(from: layoutStarted, to: layoutEnded)) ms width \(width)")
            }
            expandedLayout = layout
            height = layout.height
            nameHeight = NewsExpandedPostLayout.nameHeight
            compactTextSize = .zero
        } else {
            let contentWidth = width - compactLayout.inset * 2 - (hasThumbnail ? compactLayout.reserve : 0)
            let body = compactBody
            nameHeight = NewsPostRowItem.compactNameHeight
            compactTextSize = body.size(width: max(contentWidth, 30), lines: hasThumbnail ? compactLayout.lines : 3)
            height = NewsRowMeasurement.compactHeight(header: max(Self.avatarSize, nameHeight), body: body.isEmpty ? nil : compactTextSize.height,
                                                       hasFile: !NewsPostFile.items(post).isEmpty, thumbnail: hasThumbnail, layout: compactLayout)
        }
        let partsStarted = ProcessInfo.processInfo.systemUptime
        let measure = NewsPostRowMeasure(width: width, height: height, headerHeight: max(NewsPostRowItem.avatarSize, nameHeight),
                                         nameHeight: nameHeight, compactTextSize: compactTextSize, expandedLayout: expandedLayout)
        let parts = makeRecordParts(measure)
        let payload = NewsPostRowPayload(measure: measure, parts: parts)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("parts \(post.identity) main \(Thread.isMainThread) \(NewsFeedTrace.ms(from: partsStarted, digits: 3)) ms size \(NewsFeedTrace.ms(from: sizeStarted, to: partsStarted, digits: 3)) ms")
        }
        return payload
    }

    func attachPayload(_ payload: NewsPostRowPayload) {
        let measure = payload.measure
        payloadLock.lock()
        self.payload = payload
        measuredWidth = measure.width
        measuredHeight = measure.height
        headerHeight = measure.headerHeight
        compactTextSize = measure.compactTextSize
        galleryBand = measure.expandedLayout.map { ($0.galleryY, $0.gallerySize.height) } ?? (0, 0)
        measuredReadLayout = nil
        payloadLock.unlock()
        _ = super.makeSize(measure.width)
    }

    func preparePayload(width: CGFloat) {
        attachPayload(makePayload(width: width))
    }

    @discardableResult
    func buildPayload(width: CGFloat, reason: String) -> NewsPostRowPayload {
        let started = ProcessInfo.processInfo.systemUptime
        let made = makePayload(width: width)
        attachPayload(made)
        NewsFeedTrace.log(String(format: "payload main %@ %.2f ms %@", post.identity, (ProcessInfo.processInfo.systemUptime - started) * 1000, reason))
        return made
    }

    func releasePayload() {
        payloadLock.lock()
        let released = payload
        payload = nil
        measuredReadLayout = nil
        payloadLock.unlock()
        guard let released else { return }
        #if DEBUG
        if NewsPostRowPayload.checksRoundTrip {
            checkRoundTrip(released)
        }
        #endif
    }

    private var readMetricsLayout: NewsExpandedPostLayout {
        if let expandedLayout {
            return expandedLayout
        }
        if let measuredReadLayout {
            return measuredReadLayout.layout
        }
        let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
        measuredReadLayout = NewsReadMetricsLayout(layout)
        return layout
    }

    var fullHeightForReadMetrics: CGFloat {
        return readMetricsLayout.fullHeight
    }

    func albumReadMetrics(viewport: CGRect) -> [MessageId: NewsAlbumReadGeometry] {
        let layout = readMetricsLayout
        let textId = post.message.id
        let textHeight = layout.body?.size.height ?? 0
        let fullTextHeight = textHeight + layout.previewFrame.height
        let offset = galleryOffset
        var geometry: [MessageId: NewsAlbumReadGeometry] = [:]

        if isExpanded {
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: textHeight, frame: layout.bodyFrame, viewport: viewport)
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: layout.previewFrame.height, frame: layout.previewFrame, viewport: viewport)
        } else {
            let textFrame = compactLayoutFrames.text
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: fullTextHeight, frame: textFrame, viewport: viewport)
        }

        var compactThumbnail = compactLayoutFrames.thumbnail
        for ((message, media), frame) in zip(post.galleryItems, layout.galleryItems) {
            let displayedFrame: CGRect?
            if isExpanded {
                displayedFrame = frame.offsetBy(dx: layout.bodyFrame.minX - offset, dy: layout.galleryY)
            } else if message.id == post.mediaMessage?.id, post.media?.isEqual(to: media) == true {
                displayedFrame = compactThumbnail
                compactThumbnail = nil
            } else {
                displayedFrame = nil
            }
            geometry[message.id, default: NewsAlbumReadGeometry()].add(fullHeight: frame.height, frame: displayedFrame, viewport: viewport)
        }

        if !isExpanded, let mediaId = post.mediaMessage?.id, let compactThumbnail, viewport.intersects(compactThumbnail), geometry[mediaId]?.isVisible != true {
            geometry[mediaId] = NewsAlbumReadGeometry(unmeasuredVisible: true)
        }
        return geometry.filter { $0.value.isVisible }
    }

    func rangesForReadMetrics(top: CGFloat, bottom: CGFloat) -> [Range<CGFloat>] {
        let fullHeight = self.fullHeightForReadMetrics
        guard top < bottom, fullHeight > 0 else { return [] }
        if let layout = self.expandedLayout, layout.hasMore {
            var ranges: [Range<CGFloat>] = []
            let headEnd = min(bottom, layout.bodyFrame.maxY)
            if top < headEnd {
                ranges.append(top..<headEnd)
            }
            let tailStart = max(top, layout.previewFrame.minY)
            if tailStart < bottom {
                let delta = layout.fullTailStart - layout.previewFrame.minY
                let mappedStart = max(0, tailStart + delta)
                let mappedEnd = min(fullHeight, bottom + delta)
                if mappedStart < mappedEnd {
                    ranges.append(mappedStart..<mappedEnd)
                }
            }
            return ranges
        }
        let end = min(bottom, fullHeight)
        return top < end ? [top..<end] : []
    }

    override var height: CGFloat {
        return measuredHeight
    }

    var accessibilityLabel: String {
        return nameText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var accessibilityValue: String {
        if let existing = cachedCompactBody {
            return existing.text.spoken
        }
        let message = post.message
        if !message.text.isEmpty {
            let cut = newsCompactCut(message.text.replacingOccurrences(of: "\n", with: " "))
            let needsRichSpoken = message.attributes.contains { attribute in
                guard let entities = attribute as? TextEntitiesMessageAttribute else { return false }
                return entities.entities.contains { entity in
                    guard entity.range.upperBound <= cut.length else { return false }
                    switch entity.type {
                    case .CustomEmoji, .FormattedDate:
                        return true
                    default:
                        return false
                    }
                }
            }
            if !needsRichSpoken {
                return cut.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return compactBody.text.spoken
    }

    func open() {
        guard !isLeaving else {
            return
        }
        if isExpanded, expandedLayout?.hasMore == true { arguments.expandText(post) }
        else { arguments.open(post) }
    }

    func openGallery(_ index: Int, source: @escaping (Int) -> LoomHost?) {
        let media = post.galleryItems
        guard media.indices.contains(index) else { return }
        let (message, selectedMedia) = media[index]
        let eventTime = Int32(clamping: Int64(Date().timeIntervalSince1970))
        let post = self.post
        let service = arguments.service
        AppActions.perform(.newsOpenGallery, context, (media.map { $0.1 }, message, index, source, { durationMs in
            if let kind = EngineFeedMediaKind(media: selectedMedia) {
                post.report(.openMedia(kind), service: service, messageId: message.id, durationMs: durationMs, eventTime: eventTime)
            }
        }))
    }

    func menuData(key: Int) -> Value {
        let link = self.link
        return .record([
            "key": .int(key), "reader": .bool(isReader), "expanded": .bool(isExpanded),
            "locked": .bool(post.locksDisplayMode), "protected": .bool(post.message.isCopyProtected()),
            "swipes": .bool(swipes), "forYou": .bool(post.presentationScope == 0),
            "hasLink": .bool(link != nil), "shareableLink": .bool(link.flatMap(URL.init(string:)) != nil),
            "joined": .bool(post.isJoined), "inNews": .bool(post.isInNews),
        ])
    }

    func toggleReaction(_ id: String) {
        guard let reaction = NewsPostReactionChip.reaction(id) else { return }
        toggleReaction(reaction)
    }

    func toggleReaction(_ reaction: MessageReaction.Reaction) {
        guard isReader, reaction != .stars else { return }
        Platform.current.haptics.perform(.alignment, performanceTime: .default)
        let values = newsUpdatedReactions(post.message, toggling: reaction, limit: context.isPremium ? 3 : 1)
        _ = updateMessageReactionsInteractively(account: context.account, messageIds: [post.message.id], reactions: values, isLarge: false, storeAsRecentlyUsed: true).startStandalone()
    }

    func performMenu(_ action: String, anchor: PlatformHost?) {
        let post = self.post
        let arguments = self.arguments
        switch action {
        case "displayMode":
            arguments.toggleDisplayMode(post)
        case "open":
            arguments.open(post)
        case "forward":
            guard !post.message.isCopyProtected() else { return }
            AppActions.perform(.newsForward, context, (post.albumMessages.isEmpty ? [post.messageId] : post.albumMessages.map { $0.id }, {
                post.report(.forward(.copyLink), service: arguments.service)
            }))
        case "shareExternally":
            guard !post.message.isCopyProtected(), let url = link.flatMap(URL.init(string:)), let anchor, let window = anchor.hostWindow else { return }
            Platform.current.sharing.showPicker(items: [.url(url)], relativeTo: anchor.rect(anchor.bounds, toHost: nil), in: window, preferredEdge: .maxY) { shared in
                if shared { post.report(.forward(.external), service: arguments.service) }
            }
        case "interesting":
            perform(.interesting)
        case "notInterested":
            perform(.notInterested)
        case "comments":
            AppActions.perform(.newsOpenComments, context, post.message.id)
        case _ where action.hasPrefix("react:"):
            toggleReaction(String(action.dropFirst("react:".count)))
        case "openChannel":
            arguments.openPeer(post)
        case "hideFromForYou":
            arguments.hideFromForYou(post)
        case "copyLink":
            guard let link else { return }
            post.report(.forward(.copyLink), service: arguments.service)
            arguments.copyLink(link)
        case "removeFromNews":
            arguments.removeFromNews(post.peer)
        default:
            break
        }
    }
}
