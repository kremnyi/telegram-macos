import ChatCore
import ChatListUI
import FeatureScreensUI
import Foundation
import InputDataUI
import Localization
import LoomCore
import LoomPlugins
import LoomUI
import PlatformServices
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension TelegramLoomPlugins {
    public static func refreshHooks() {
        let points = service?.runtime.activePoints ?? []
        ChatPluginHooks.messageMenu = points.contains(.messageMenu) ? { context, message in
            existing(context)?.menu(.messageMenu(pluginMessage(message))) ?? []
        } : nil
        let chatMenu: ((any AccountContextProtocol, PeerId) -> [ContextMenuItem])? =
            points.isDisjoint(with: [.chatMenu, .sidePanel, .floatingPanel, .chatListBadge, .page, .modal]) ? nil : { context, peer in
                guard let service = existing(context) else { return [] }
                let peer = pluginPeer(peer)
                return service.menu(.chatMenu(peer)) + service.menu(.sidePanel(peer)) + service.menu(.floatingPanel(peer)) +
                    service.menu(.chatListBadge(peer)) + service.menu(.page(peer)) + service.menu(.modal(peer))
            }
        ChatPluginHooks.chatMenu = chatMenu
        ChatListPluginHooks.menu = chatMenu
        ChatPluginHooks.header = points.contains(.chatHeader) ? { context, peerId, peer in
            existing(context)?.interface.header(for: pluginPeer(peerId), kind: pluginChatKind(peer)).map { LoomViewSlot($0) }
        } : nil
        ChatPluginHooks.hasSidePanel = points.contains(.sidePanel) ? { context, peer in
            existing(context)?.hasSidePanel(pluginPeer(peer)) ?? false
        } : nil
        ChatPluginHooks.toggleSidePanel = { context, peer, view, id in
            existing(context)?.toggleSidePanel(pluginPeer(peer), anchor: view.interactionView(id: id, capturesSnapshot: false) ?? view)
        }
        ChatPluginHooks.inputAccessory = points.contains(.chatInputAccessory) ? { context, peer, prefix in
            existing(context)?.interface.inputAccessory(for: pluginPeer(peer), prefix: prefix).map { (LoomViewSlot($0.view), $0.updatePrefix, $0.isActive, $0.close) }
        } : nil
        ChatPluginHooks.command = points.contains(.command) ? { context, peer, text in
            guard let service = existing(context), let (item, input) = service.runtime.command(text, peer: pluginPeer(peer)) else { return false }
            service.interface.present(item, context: input)
            return true
        } : nil
        ChatListPluginHooks.headerMenu = { context in
            ChatListPluginHooks.headerMenuItems(existing(context)?.chatListMenuGroups() ?? [])
        }
        ChatListPluginHooks.hasBadges = points.contains(.chatListBadge) ? { existing($0) != nil } : nil
        ChatListPluginHooks.badge = points.contains(.chatListBadge) ? { context, peer in
            existing(context)?.interface.badge(for: pluginPeer(peer))
        } : nil
        let hasOverlays = points.contains(.overlay)
        LoomScreenOverlayHooks.didAppear = hasOverlays ? { controller in
            guard controller.isLoaded(), let id = overlayScreenId(controller), let overlays = service?.interface.overlays,
                  overlays.wants(.screen(id)) else { return }
            overlays.attach(.screen(id), payload: controller.overlayContext, to: controller.view)
            observeOverlayContext(controller)
        } : nil
        LoomScreenOverlayHooks.didDisappear = hasOverlays ? { controller in
            guard controller.isLoaded() else { return }
            service?.interface.overlays.detach(from: controller.view)
        } : nil
        WidgetPluginHooks.cards = points.contains(.widget) ? { context in
            guard let service = existing(context), let context = service.context else { return [] }
            return service.runtime.contributions(LoomPluginPoint.widget).prefix(4).compactMap {
                let mount = PluginMount(context, item: $0)
                mount.widgets = service
                return LoomScreens.controller("plugin.mount", context: context, native: ["mount": mount]) as? LoomScreenController
            }
        } : nil
    }

    public static func link(_ url: String, context: any AccountContextProtocol) -> Bool {
        guard url.hasPrefix("tg://plugin"), let service = existing(context) else { return false }
        if url.hasPrefix("tg://plugins") { return service.interface.openCatalogLink(url) }
        guard url.hasPrefix("tg://plugin?"), let (item, input) = service.runtime.link(url) else { return false }
        service.interface.confirmLink(item, context: input)
        return true
    }

    private static func overlayScreenId(_ controller: LoomScreenController) -> String? {
        if controller.screenId == "audio.profileplayer", controller.loomView?.runtime.value(of: "chatQueue") == .bool(true) {
            return "audio.playerlist"
        }
        return controller.screenId
    }

    private static func observeOverlayContext(_ controller: LoomScreenController) {
        controller.observeOverlayContext { [weak controller] payload in
            guard let controller, controller.isLoaded() else { return }
            service?.interface.overlays.update(payload: payload, for: controller.view)
        }
    }

    static func visibleOverlayTargets() -> [LoomPluginOverlayPlacement] {
        var placements: [LoomPluginOverlayPlacement] = LoomScreenController.visible.compactMap { controller in
            guard controller.isLoaded(), let id = overlayScreenId(controller) else { return nil }
            observeOverlayContext(controller)
            return LoomPluginOverlayPlacement(target: .screen(id), container: controller.view, payload: controller.overlayContext)
        }
        if let columns = service?.panes?.overlayColumns {
            placements.append(LoomPluginOverlayPlacement(target: .leftColumn, container: columns.left))
            placements.append(LoomPluginOverlayPlacement(target: .rightColumn, container: columns.right))
        }
        return placements
    }

    private static func pluginChatKind(_ peer: Peer?) -> LoomPluginChatKind? {
        switch peer {
        case let user as TelegramUser:
            return user.botInfo != nil ? .bots : .users
        case is TelegramGroup:
            return .groups
        case let channel as TelegramChannel:
            if case .group = channel.info {
                return .groups
            }
            return .channels
        default:
            return nil
        }
    }
}

extension TelegramLoomPluginAccount {
    func setCurrentScreen(_ screen: String, peer: PeerId?, view: PlatformHost?) {
        let target: LoomPluginOverlayTarget? = screen == "chat" ? .chat : (screen == "profile" ? .profile : nil)
        let peer = peer.map(TelegramLoomPlugins.pluginPeer)
        runtime.setCurrentScreen(peer, screen: screen)
        interface.overlays.showContext(target, peer: peer, in: view)
    }

    func showChatListOverlay(in view: PlatformHost) {
        if interface.overlays.wants(.chatList) {
            interface.overlays.attach(.chatList, to: view)
        } else {
            interface.overlays.detach(from: view)
        }
    }

    var tabs: [LoomPluginContribution] { Array(runtime.contributions(LoomPluginContext.tab).prefix(2)) }

    var emptyChat: (item: LoomPluginContribution, key: String)? {
        guard let item = runtime.emptyChat, let digest = runtime.registry.record(item.pluginID)?.digest else { return nil }
        return (item, item.pluginID + ":" + item.entryID + ":" + digest + ":" + appCurrentLanguage.primaryLanguage.languageCode)
    }

    fileprivate func hasSidePanel(_ peer: LoomPluginPeer) -> Bool {
        !runtime.contributions(.sidePanel(peer)).isEmpty
    }

    fileprivate func toggleSidePanel(_ peer: LoomPluginPeer, anchor: PlatformHost) {
        let context = LoomPluginContext.sidePanel(peer)
        let contributions = runtime.contributions(context)
        let rows = menuRows(contributions)
        let items = (rows.asList ?? []).compactMap { row -> LoomPluginContribution? in
            guard case let .record(fields) = row, let index = fields["id"]?.asInt, contributions.indices.contains(index) else { return nil }
            return contributions[index]
        }
        if interface.closeDockedPanel(of: items) {
            return
        }
        if items.count == 1, let item = items.first {
            interface.present(item, context: context)
            return
        }
        guard let event = Platform.current.input.currentEvent, !items.isEmpty else { return }
        LoomMenuHost.show("plugin.contributions.menu", bundle: LoomPluginInterface.settingsBundle, data: .list(contributions.map { .string($0.title) }), event: event, for: anchor) { [weak self] _, args in
            guard let index = args.first?.asInt, contributions.indices.contains(index) else { return }
            self?.interface.present(contributions[index], context: context)
        }
    }

    fileprivate func chatListMenuGroups() -> [ChatListPluginMenuGroup] {
        interface.chatListMenuGroups().map { group in
            let entry = { (item: LoomPluginContribution) in
                ChatListPluginMenuEntry(title: item.title, open: { [weak self] in self?.interface.openChatListMenu(item) })
            }
            return ChatListPluginMenuGroup(items: group.items.map(entry), more: group.more.map(entry), moreTitle: L.plugins.chatListMenuMore(group.pluginName))
        }
    }

    fileprivate func menu(_ context: LoomPluginContext) -> [ContextMenuItem] {
        let items = runtime.contributions(context)
        return menuItems(menuRows(items), items, context)
    }

    private func menuRows(_ items: [LoomPluginContribution]) -> Value {
        LoomMenuHost.rows("plugin.contributions.menu", bundle: LoomPluginInterface.settingsBundle, data: .list(items.map { .string($0.title) }), handler: "rows")
    }

    private func menuItems(_ rows: Value, _ items: [LoomPluginContribution], _ context: LoomPluginContext) -> [ContextMenuItem] {
        LoomMenuHost.items(rows) { [weak self] id in
            guard let index = id.asInt, items.indices.contains(index) else { return }
            self?.interface.present(items[index], context: context)
        }
    }
}

final class PluginMount: LoomScreenLibrary {
    weak var screen: LoomScreenController?
    private weak var context: (any AppAccountContext)?
    fileprivate weak var widgets: TelegramLoomPluginAccount?
    private let item: LoomPluginContribution?
    private var session: LoomPluginSession?
    private var widgetView: LoomView?
    private let appearance = MetaDisposable()
    private(set) var page: LoomPluginPage?
    var onEnded: (() -> Void)?
    private static let arrowKeys: [KeyboardKey] = [.UpArrow, .DownArrow, .LeftArrow, .RightArrow]

    init(_ context: any AppAccountContext, item: LoomPluginContribution? = nil, page: LoomPluginPage? = nil) {
        self.context = context
        self.item = item
        self.page = page
    }

    deinit {
        appearance.dispose()
        release()
    }

    static func binding(_ controller: LoomScreenHost?) -> PluginMount? {
        (controller as? LoomScreenController)?.host()
    }

    static func emptyPane(_ controller: LoomScreenHost?) -> PluginMount? {
        guard let mount = binding(controller), mount.item?.point == .emptyChat else { return nil }
        return mount
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.title = item?.title ?? page?.title
        screen.state = [
            "kind": .string(item?.point.rawValue ?? "page"),
            "keepsInNavigation": page.map { .bool($0.keepsInNavigation) } ?? .null,
            "controlsInset": LoomSkinHost.token("windowControlsInset", screen: "plugin.mount").map(Value.int) ?? .null
        ]
        screen.media = { [weak self] element, _ in self?.content(element) }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onEvent = { [weak self] event, _ in self?.perform(event) }
        screen.isEmbeddedPage = page?.ownsHeader != false
        screen.isBarReal = page != nil
        guard let page else { return }
        screen._frameRect = page.view.frame
        screen.trailingBarFactory = { [weak page] screen in
            guard let badge = page?.badge else { return nil }
            badge.frame.size.height = screen.barHeight
            return LoomDocumentModalView.HostedControl(view: badge)
        }
        page.onDismiss = { [weak self] in self?.ended() }
        page.onBack = { [weak screen] in
            guard let screen, let navigation = screen.navigationController, navigation.controller === screen else { return }
            navigation.back()
        }
    }

    func release() {
        session?.cancel()
        page?.close()
    }

    private func content(_ element: Element) -> LoomNativeControl? {
        guard element.style.image == "plugin:content" else { return nil }
        if let widgets, let item {
            if let view = widgetView { return LoomDocumentModalView.HostedControl(view: view) }
            guard let session = try? widgets.runtime.open(item, context: .widget(nil, size: item.widgetSize ?? .medium)) else { return nil }
            guard let view = session.makeView(theme: widgets.themeProvider(), frame: element.frame) else {
                session.cancel()
                return nil
            }
            self.session = session
            widgetView = view
            appearance.set((themeSignal |> deliverOnMainQueue).start(next: { [weak widgets, weak view] _ in
                if let widgets { view?.theme = LoomPluginRuntime.sandboxedTheme(widgets.themeProvider()) }
            }))
            session.onCancel = { [weak self] in self?.ended() }
            return LoomDocumentModalView.HostedControl(view: view)
        }
        if page == nil, let item, let context, case let .record(insets) = element.style.playback {
            page = TelegramLoomPlugins.existing(context)?.interface.makeTabPage(item, size: element.frame.size, leadingInset: insets["leading"]?.asDouble ?? 0)
            page?.onDismiss = { [weak self] in self?.ended() }
            if page == nil { ended() }
        }
        return page.map { LoomDocumentModalView.HostedControl(view: $0.view) }
    }

    private func ended() {
        page = nil
        session = nil
        widgetView = nil
        appearance.set(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.page == nil, self.session == nil else { return }
            self.screen?.handle("ended")
        }
    }

    private func perform(_ event: String) {
        guard let screen else { return }
        switch event {
        case "route":
            for key in Self.arrowKeys { screen.window?.set(key, nil, with: screen, priority: .high) { [weak self] in self?.page?.routeArrow($0) == true ? .invoked : .rejected } }
        case "stopRouting":
            for key in Self.arrowKeys { screen.window?.remove(key, of: screen) }
        case "clearPeer": context?.globalPeerHandler.set(.single(nil))
        case "close": release()
        case "checkStack": if screen.navigationController?.stack.firstIndex(of: screen) == nil { release() }
        case "removed": if screen.view.window == nil { release() }
        case "fallback": onEnded?()
        case "dismiss":
            guard let navigation = screen.navigationController, navigation.stack.firstIndex(of: screen) != nil else { return }
            if navigation.controller === screen { navigation.back() } else { navigation.removeImmediately(screen) }
        default: break
        }
    }
}
