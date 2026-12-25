import InputDataUI
import LoomCore; import Foundation
import AppAnalytics
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices; import FoundationUtils
import InputView
import TelegramContext
import TelegramCore

public struct ChatCompactRowsHooks {
    public static var shared = ChatCompactRowsHooks()

    public var chatMenuItems: (Message, ChatHistoryEntry?, (ChatDrawnSelectableText?, LinkType?)?, ChatInteraction) -> Signal<[ContextMenuItem], NoError> = { _, _, _, _ in .complete() }
    public var activateSticker: (ChatCompactStickerItem) -> Bool = { _ in false }
    public var isRichShowMoreExpanded: (MessageId) -> Bool = { _ in false }
    public var historyListItem: (AnyObject, Int) -> HostedRowItem? = { _, _ in nil }
    public var serviceAction: (ChatHistoryEntry) -> TelegramMediaAction? = { _ in nil }
    public var makeReactionPeerMenuItem: (@escaping () -> Void, Peer, any AccountContextProtocol, ChatReactionsLayout.Reaction.Source, Int32?, Message, MessageReaction.Reaction, AnalyticsContext) -> ContextMenuItem = { handler, peer, _, _, _, _, _, _ in ContextMenuItem(peer.displayTitle, handler: handler) }

    public init() {}
}

public enum ChatCompactRowHelpers {
    public static func addStatus(_ status: ChatCompactChrome.Header.Status, frame: CGRect, message: Message?, to chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(frame) else { return false }
        if let image = status.image {
            var rect = CGRect(origin: .zero, size: frame.size).focus(image.backingSize)
            rect.origin.x = 0
            chrome.marks.append(ChatLoomTextBubble.Check(image: image, frame: rect.offsetBy(dx: frame.minX, dy: frame.minY)))
        } else if let fileId = status.peer.emojiStatus?.fileId {
            let file = ChatLoomDrawnRowChrome.statusFile(fileId, message: message)
            chrome.badges.append(.init(region: .status, frame: frame, artwork: .status(fileId: fileId, file: file, color: status.color)))
        }
        chrome.regions.append((.status, frame))
        chrome.families.insert(.authorStatus)
        return true
    }

    public static func mediaProtected(_ message: Message, cachedData: CachedPeerData?) -> Bool {
        message.containsSecretMedia || message.isCopyProtected(cachedData: cachedData)
    }

    public static func mediaRevision(_ id: MediaId?) -> String {
        id.map { "\($0.namespace)_\($0.id)" } ?? "none"
    }

    private static let preparation = DispatchQueue(label: "org.telegram.ChatCompactMedia.prepare", qos: .userInitiated)

    public static func prepareMedia<T>(_ body: @escaping () -> T) -> T {
        prepareMedia(body, on: preparation)
    }

    static func prepareMedia<T>(_ body: @escaping () -> T, on queue: DispatchQueue) -> T {
        guard Thread.isMainThread else { return body() }
        var result: T?
        let work = DispatchWorkItem { result = body() }
        queue.async(execute: work)
        work.wait()
        return result!
    }

    static func admitsServiceCard(_ message: Message) -> Bool {
        message.forwardInfo == nil && message.adAttribute == nil && !message.hasHTMLContent
            && !message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
            && message.activeEphemeralReplacementMessage == nil && message.scheduleRepeatPeriod == nil
    }

    public static func mediaEligible(_ message: Message, data: ChatHistoryEntryData, interaction: ChatInteraction, allowsPrivateContent: Bool = false, allowsViewOnce: Bool = false) -> Bool {
        message.media.count == 1 && ChatCompactForward.supports(message)
            && admitsMedia(message, data: data, interaction: interaction, allowsPrivateContent: allowsPrivateContent, allowsViewOnce: allowsViewOnce)
    }

    static func admitsMedia(_ message: Message, data: ChatHistoryEntryData, interaction: ChatInteraction, allowsPrivateContent: Bool, allowsViewOnce: Bool = false) -> Bool {
        !interaction.isMemberTagPreview && !data.isFakeMessage
            && (message.autoclearTimeout == nil || allowsViewOnce)
            && (allowsPrivateContent || message.activeEphemeralReplacementMessage == nil)
            && !ChatCompactChrome.hidesSecretMediaTimer(message)
            && ChatCompactChrome.admitsMediaMessage(message, mode: interaction.mode, allowsPrivateContent: allowsPrivateContent)
            && ChatCompactChrome.chat(message, interaction: interaction) != nil
            && ChatCompactChrome.admitsLog(data.additionData, interaction: interaction)
            && message.restrictedText(interaction.interactionContext.contentSettings) == nil
    }
}

public func showCopyRestriction(_ message: Message, chatInteraction: ChatInteraction) -> Bool {
    guard message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData) else { return false }
    showProtectedCopyAlert(message, for: chatInteraction.interactionContext.window)
    return true
}

public func restrictCopying(_ interactions: TextViewInteractions, message: Message, chatInteraction: ChatInteraction, isBlocked: @escaping () -> Bool) {
    let copy = interactions.copy, processURL = interactions.processURL, makeLinkType = interactions.makeLinkType
    let explain = { [weak chatInteraction] in
        if let chatInteraction { _ = showCopyRestriction(message, chatInteraction: chatInteraction) }
    }
    interactions.copy = {
        guard isBlocked() else { return copy?() ?? false }
        explain()
        return true
    }
    interactions.processURL = { link in
        guard case .code = makeLinkType((link, "")), isBlocked() else { return processURL(link) }
        explain()
    }
}
