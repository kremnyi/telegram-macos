import Foundation
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum NewsPostStars {
    static let send = "stars:send"
    static let sheet = "stars:sheet"

    static func handles(_ action: String) -> Bool {
        action == send || action == sheet
    }

    static func perform(_ action: String, context: any AccountContextProtocol, messageId: MessageId, sent: @escaping () -> Void) {
        if action == sheet {
            AppActions.perform(.newsStarReactionsSheet, context, messageId)
        } else {
            Platform.current.haptics.perform(.alignment, performanceTime: .default)
            AppActions.perform(.newsSendStarsReaction, context, (messageId, sent))
        }
    }
}

public func sendNewsStarsReaction(context: any AccountContextProtocol, messageId: MessageId, sent: @escaping () -> Void) {
    let stars: (EngineMessage?) -> Int32 = { message in
        message?._asMessage().effectiveReactions(isTags: false)?.first(where: { $0.value == .stars })?.count ?? 0
    }
    let item = TelegramEngine.EngineData.Item.Messages.Message(id: messageId)
    _ = (context.engine.data.get(item) |> deliverOnMainQueue).startStandalone(next: { message in
        let before = stars(message)
        context.reactions.sendStarsReaction(messageId, count: 1)
        let counts: Signal<Int32, NoError> = context.engine.data.subscribe(item) |> map { stars($0) }
        let raised: Signal<Int32, NoError> = counts |> filter { $0 > before } |> take(1) |> timeout(3.0, queue: .mainQueue(), alternate: .complete())
        _ = (raised |> deliverOnMainQueue).startStandalone(next: { _ in
            sent()
        })
    })
}

struct NewsPostReactionsLayout: Equatable {
    static let iconSize: CGFloat = 20
    static let insetLeading: CGFloat = 9
    static let insetInner: CGFloat = 6
    static let insetTrailing: CGFloat = 11

    let chips: [NewsPostReactionChip]
    let height: CGFloat

    init?(message: Message, width: CGFloat) {
        guard let reactions = message.effectiveReactions(isTags: false), !reactions.isEmpty else { return nil }
        chips = newsOrderedReactions(reactions).map { reaction in
            let count = Int(reaction.count).prettyNumber
            let textWidth = LoomCoreTextBackend.Label(count, font: .normal(13)).layout(width: 200, lineLimit: 1, alignment: .natural)?.size.width ?? 0
            let width = NewsPostReactionsLayout.insetLeading + NewsPostReactionsLayout.iconSize + NewsPostReactionsLayout.insetInner + textWidth + NewsPostReactionsLayout.insetTrailing
            return NewsPostReactionChip(id: NewsPostReactionChip.id(reaction.value), reaction: reaction.value, count: count, chosen: reaction.isSelected, width: ceil(width))
        }
        height = NewsRowMeasurement.wrappedHeight(kind: "reactions", widths: chips.map(\.width), width: width)
    }
}

extension NewsReactionAccessCache {
    func contextReactions(message: Message, peerId: PeerId) -> [ContextReaction] {
        guard let available, let allowed = allowed[peerId] else { return [] }
        let selected = Set((message.effectiveReactions(isTags: false) ?? []).filter(\.isSelected).map(\.value))
        let enabled = available.reactions.filter(\.isEnabled)
        func builtin(_ reaction: AvailableReactions.Reaction) -> ContextReaction {
            .builtin(value: reaction.value, staticFile: reaction.staticIcon._parse(), selectFile: reaction.selectAnimation._parse(), appearFile: reaction.appearAnimation._parse(), isSelected: selected.contains(reaction.value))
        }
        switch allowed {
        case .all:
            return enabled.filter { !$0.isPremium }.map(builtin)
        case let .limited(list):
            return list.compactMap { value in
                switch value {
                case .builtin:
                    return enabled.first { $0.value == value }.map(builtin)
                case let .custom(fileId):
                    return .custom(value: value, fileId: fileId, nil, isSelected: selected.contains(value))
                case .stars:
                    return nil
                }
            }
        case .empty:
            return []
        }
    }
}

extension NewsPostRowItem {
    var chosenReactions: Set<MessageReaction.Reaction> {
        Set((post.message.effectiveReactions(isTags: false) ?? []).filter(\.isSelected).map(\.value))
    }
}
