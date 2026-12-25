import ChatHistoryModel
import ChatModeTypes
import ChatPermissions
import FeatureScreensUI
import Foundation
import InputDataUI
import LoomCore
import LoomPlugins
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

extension TelegramLoomPluginAccount {
    func connectActions(_ context: any AppAccountContext) {
        runtime.composerBackend = { [weak context] in
            context.map { LoomTelegramComposerBackend(engine: $0.engine) }
        }
        runtime.botTransport = LoomPluginBotHTTP(initData: { [weak context] bot, complete in
            guard let context else {
                complete(nil)
                return {}
            }
            let engine = context.engine
            let signal = pluginBotID(bot.username, context: context)
                |> mapToSignalPromotingError { id -> Signal<RequestWebViewResult, RequestWebViewError> in
                    guard let id else { return .fail(.generic) }
                    return engine.messages.requestWebView(peerId: id, botId: id, url: bot.origin + "/", payload: nil, themeParams: nil, fromMenu: true, replyToMessageId: nil, threadId: nil)
                }
                |> deliverOnMainQueue
            let disposable = signal.start(next: { result in
                complete(LoomPluginBot.initData(fromWebAppURL: result.url))
            }, error: { _ in
                complete(nil)
            }, completed: {
                complete(nil)
            })
            return { disposable.dispose() }
        })
        runtime.showNotification = { [weak context] title, text in
            guard let context else { return }
            guard Platform.current.notifications.isSupported, !Platform.current.application.isActive else {
                LoomAppUI.toast(text, title: title, for: context.window)
                return
            }
            Platform.current.notifications.post(PlatformNotificationRequest(identifier: "loom.plugin." + UUID().uuidString, title: title, body: text), completion: nil)
        }
        runtime.openChatAction = { [weak self, weak context] peer, message in
            guard let self, let context, let panes, runtime.available, runtime.isPeerVisible(peer),
                  let parsed = TelegramReadPeerID(peer.id) else { return false }
            let peerId = PeerId(namespace: ._internalFromInt32Value(parsed.namespace), id: ._internalFromInt64Value(parsed.id))
            panes.openChat(peerId, at: message.flatMap { TelegramReadMessageID($0.id) }.map { MessageId(peerId: peerId, namespace: $0.namespace, id: $0.id) })
            Platform.current.application.activate(ignoringOtherApps: true)
            context.window.makeKeyAndOrderFront(nil)
            return true
        }
        runtime.openApprovedURL = { [weak context, weak runtime] url, call in
            guard LoomPluginRuntime.isTelegramLink(url) else {
                call.reply(.bool(Platform.current.workspace.open(url)))
                return
            }
            guard let context, runtime?.available == true, runtime?.telegramLinkAllowed?(url) == true else {
                call.reply(.bool(false))
                return
            }
            let inapp = inApp(for: url.absoluteString as NSString, context: context, openInfo: { [weak context, weak runtime] peerId, _, postId, action in
                guard let context, let runtime, runtime.available,
                      let peer = LoomPluginPeer(telegramReadPeerKey(peerId)), runtime.isPeerVisible(peer) else { return }
                context.pushChat(peerId, focus: .init(messageId: postId), action: action)
            })
            switch inapp {
            case .nothing:
                call.reply(.bool(false))
            case .external:
                call.reply(.bool(url.scheme?.lowercased() != "tg" && Platform.current.workspace.open(url)))
            default:
                execute(inapp: inapp)
                Platform.current.application.activate(ignoringOtherApps: true)
                context.window.makeKeyAndOrderFront(nil)
                call.reply(.bool(true))
            }
        }
        runtime.paymentBackend = TelegramLoomPluginPayments(context: context, runtime: runtime)
        runtime.shareAction = { [weak context, weak runtime] _, request, completion in
            guard let context, runtime?.available == true else {
                completion(false)
                return
            }
            let content = ShareImageObject.Content.post(image: request.image, preview: request.preview, caption: request.caption)
            preselectedPeer(context, request.peer, for: ShareImageObject(context, content)) { [weak context, weak runtime] selected in
                guard let context, runtime?.available == true,
                      let modal = LoomScreens.modal("share.modal", context: context, native: ["share": ShareImageObject(context, content, selected: selected), "completion": completion]) else {
                    completion(false)
                    return
                }
                Platform.current.application.activate(ignoringOtherApps: true)
                LoomScreens.present(modal, for: context.window)
            }
        }
        interface.pushPage = { [weak context] page in
            guard let context else { return false }
            return LoomScreens.open("plugin.mount", context: context, native: ["mount": PluginMount(context, page: page)], presentation: .push) != nil
        }
    }
}

private func preselectedPeer(_ context: any AppAccountContext, _ peer: LoomPluginPeer?, for share: ShareImageObject, completion: @escaping (PeerId?) -> Void) {
    guard let peer, let parsed = TelegramReadPeerID(peer.id) else {
        completion(nil)
        return
    }
    let peerId = PeerId(namespace: ._internalFromInt32Value(parsed.namespace), id: ._internalFromInt64Value(parsed.id))
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { found in
        completion(found.flatMap { share.possibilityPerformTo($0._asPeer()) ? peerId : nil })
    })
}

private func pluginBotID(_ username: String, context: any AppAccountContext) -> Signal<PeerId?, NoError> {
    namedPeer(username, context: context) |> take(1) |> map { peer in
        guard case let .user(user)? = peer, user.botInfo != nil else { return nil }
        return user.id
    }
}

private final class TelegramLoomPluginPayments: LoomPluginPaymentBackend {
    private weak var context: (any AppAccountContext)?
    private weak var runtime: LoomPluginRuntime?
    private var prepared: (slug: String, invoice: TelegramMediaInvoice)?

    init(context: any AppAccountContext, runtime: LoomPluginRuntime) {
        self.context = context
        self.runtime = runtime
    }

    func invoice(slug: String, complete: @escaping (LoomPluginInvoice?) -> Void) -> () -> Void {
        prepared = nil
        guard let context else {
            complete(nil)
            return {}
        }
        let payments = context.engine.payments
        let lookup = combineLatest(payments.fetchBotPaymentForm(source: .slug(slug), themeParams: nil), payments.fetchBotPaymentInvoice(source: .slug(slug)))
            |> take(1)
            |> deliverOnMainQueue
        var answered = false
        let answer: (LoomPluginInvoice?) -> Void = { value in
            guard !answered else { return }
            answered = true
            complete(value)
        }
        let disposable = withLoomSpinner(lookup, progress: LoomSpinnerBinding.current, window: context.window, delay: LoomSpinnerBinding.control, cancellable: false).start(next: { [weak self] form, media in
            guard let bot = form.paymentBotId, bot.namespace == Namespaces.Peer.CloudUser, media.currency == form.invoice.currency else {
                answer(nil)
                return
            }
            self?.prepared = (slug, media)
            let terms = form.invoice
            answer(LoomPluginInvoice(botID: bot.id._internalGetInt64Value(), currency: terms.currency,
                                     amount: terms.prices.reduce(0) { $0 + $1.amount },
                                     recurring: terms.subscriptionPeriod != nil || media.subscriptionPeriod != nil || terms.termsInfo?.isRecurrent == true))
        }, error: { _ in
            answer(nil)
        }, completed: {
            answer(nil)
        })
        return { disposable.dispose() }
    }

    func botID(username: String, complete: @escaping (Int64?) -> Void) -> () -> Void {
        guard let context else {
            complete(nil)
            return {}
        }
        let signal = pluginBotID(username, context: context) |> then(.single(nil)) |> take(1) |> deliverOnMainQueue
        let disposable = signal.start(next: { complete($0?.id._internalGetInt64Value()) })
        return { disposable.dispose() }
    }

    func present(_ request: LoomPluginPaymentRequest, complete: @escaping (LoomPluginPaymentStatus) -> Void) {
        let ready = prepared
        prepared = nil
        guard let context, runtime?.available == true, let ready, ready.slug == request.slug,
              ready.invoice.currency == XTR, ready.invoice.subscriptionPeriod == nil else {
            complete(.failed)
            return
        }
        var delivered = false
        let deliver: (LoomPluginPaymentStatus) -> Void = { status in
            guard !delivered else { return }
            delivered = true
            complete(status)
        }
        let sheet = LoomScreens.modal("stars.purchase", context: context, native: ["invoice": ready.invoice, "source": BotPaymentInvoiceSource.slug(request.slug), "type": StarPurchaseType.bot, "completion": { (status: StarPurchaseCompletionStatus) in
            switch status {
            case .paid: deliver(.paid)
            case .cancelled: deliver(.cancelled)
            case .failed: deliver(.failed)
            }
        }])
        guard let sheet else {
            deliver(.failed)
            return
        }
        let onDeinit = sheet.onDeinit
        sheet.onDeinit = {
            onDeinit?()
            DispatchQueue.main.async { deliver(.failed) }
        }
        Platform.current.application.activate(ignoringOtherApps: true)
        LoomScreens.present(sheet, for: context.window)
    }
}

private final class LoomTelegramComposerBackend: LoomPluginComposerBackend {
    let engine: TelegramEngine

    init(engine: TelegramEngine) {
        self.engine = engine
    }

    func observeComposerPeer(_ peer: LoomPluginPeer, _ update: @escaping (LoomPluginComposerPeer?) -> Void) -> () -> Void {
        guard let id = TelegramReadPeerID(peer.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else {
            update(nil)
            return {}
        }
        let peerId = peerID(id)
        let disposable = (engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
            TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId),
            TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId),
            TelegramEngine.EngineData.Item.Peer.IsPremiumRequiredForMessaging(id: peerId)
        ) |> deliverOnMainQueue).startStandalone(next: { peer, unread, cachedData, isPremiumRequired in
            guard let peer else {
                update(nil)
                return
            }
            let rights = peer._asPeer().textSendingRights(cachedData: cachedData, isPremiumRequired: isPremiumRequired)
            update(LoomPluginComposerPeer(title: peer._asPeer().displayTitle, canSend: rights.canSend, unreadCount: unread,
                                          restriction: rights.reason))
        })
        return { disposable.dispose() }
    }

    func sendComposedText(_ text: String, to peer: LoomPluginPeer, completion: @escaping (Bool) -> Void) {
        guard let id = TelegramReadPeerID(peer.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else {
            completion(false)
            return
        }
        _ = (engine.messages.enqueueOutgoingMessage(
            to: peerID(id), replyTo: nil, threadId: nil, storyId: nil,
            content: .text(text, []), silentPosting: false, scheduleTime: nil
        ) |> deliverOnMainQueue).startStandalone(next: { ids in
            completion(ids.contains { $0 != nil })
        })
    }

    func markComposerPeerRead(_ peer: LoomPluginPeer) {
        guard let id = TelegramReadPeerID(peer.id) else { return }
        _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerID(id)], setToValue: false).startStandalone()
    }
}
