import AppAnalytics
import ChatCore
import InputDataUI
import Postbox
import TelegramCore
import TelegramContext

@available(macOS 10.15, *)
public extension AppAction where Input == (any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers, AnalyticsContext, (() -> ModalMorphRegion?)?), Output == Void {
    static var chatInputPresentWalletSend: Self { .init("chatInput.presentWalletSend") }
}

@available(macOS 10.15, *)
public func showWalletSendMoney(chatInteraction: ChatInteraction, recipient: ChatWalletSendRecipient, flyIntoChat: Bool, morphRegion: (() -> ModalMorphRegion?)? = nil) {
    let context = chatInteraction.context
    let peerId: PeerId
    switch recipient {
    case let .peer(user):
        peerId = user.id
    case .address:
        peerId = chatInteraction.peerId
    }
    let analyticsContext = chatInteraction.captureAnalyticsContext().restricting(peerId: peerId)
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    guard let walletContext = AppActions.perform(.chatInputWalletContext, context) ?? nil else {
        return
    }
    var acceptedTransferAnimation = false
    let handlers = ChatWalletSendHandlers(transferAnimationWillStart: !flyIntoChat ? nil : { [weak chatInteraction] id in
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { chatInteraction?.walletTransferAnimationStorage?.prepare(id: id) }
    }, transferAnimation: !flyIntoChat ? nil : { [weak chatInteraction] id, source in
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        acceptedTransferAnimation = chatInteraction?.walletTransferAnimationStorage?.receive(id: id, source: source) ?? false
        return acceptedTransferAnimation
    }, completed: { [weak chatInteraction] in
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        if !acceptedTransferAnimation {
            chatInteraction?.scrollToLatest(true)
        }
    })
    AppActions.perform(.chatInputPresentWalletSend, context, (walletContext, recipient, handlers, analyticsContext, morphRegion))
}
