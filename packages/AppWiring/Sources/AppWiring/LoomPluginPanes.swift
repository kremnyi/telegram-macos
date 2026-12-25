import ChatListUI
import ChatModeTypes
import ChatUI
import InputDataUI
import LoomCore
import LoomPlugins
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import TelegramCore

public func isEmptyChatPane(_ page: LoomScreenHost) -> Bool {
    (page as? LoomScreenController)?.screenId == "widget.emptychat" || PluginMount.emptyPane(page) != nil
}

protocol LoomPluginPanes: AnyObject {
    var overlayColumns: (left: PlatformHost, right: PlatformHost) { get }
    func openChat(_ peerId: PeerId, at message: MessageId?)
    func dock(_ content: LoomView?, peer: LoomPluginPeer?) -> Bool
    func selectTab(_ item: LoomPluginContribution) -> Bool
    func refreshPlugins()
}

extension MainPanes: LoomPluginPanes {
    private var plugins: TelegramLoomPluginAccount? { TelegramLoomPlugins.existing(context) }
    var overlayColumns: (left: PlatformHost, right: PlatformHost) { (shell.root.view, pages.view) }

    func openChat(_ peerId: PeerId, at message: MessageId?) {
        if let message, let chat, chat.chatLocation.peerId == peerId, chat.mode == .history {
            chat.chatInteraction.focusMessageId(nil, .init(messageId: message, string: nil), .CenterEmpty)
        } else {
            context.openChat(.peer(peerId), in: pages, focus: message.map { .init(messageId: $0, string: nil) }, additional: PluginMount.binding(pages.controller)?.page?.keepsInNavigation == true)
        }
    }

    func dock(_ content: LoomView?, peer: LoomPluginPeer?) -> Bool {
        if let content {
            guard hasSelectedChat, let chat, peer == nil || peer == TelegramLoomPlugins.pluginPeer(chat.chatInteraction.peerId) else { return false }
            pluginDock = PluginDockPane(content) { [weak self] in self?.plugins?.interface.panels.closeDocked() }
            pluginDockOwner = chat.page
        } else {
            (pluginDock, pluginDockOwner) = (nil, nil)
        }
        updateTrailing(animated: true, replacementIsPop: content == nil)
        return true
    }

    func showWaitingPlugin() {
        guard hasSelectedChat, let chat else { return }
        plugins?.interface.chatDidOpen(TelegramLoomPlugins.pluginPeer(chat.chatInteraction.peerId))
    }

    func showPluginDock(animated: Bool, replacementIsPop: Bool) -> Bool {
        guard let pluginDock else { return false }
        let page = pages.controller
        if hasSelectedChat, page === pluginDockOwner || chat.map({ plugins?.interface.panels.retargetDocked(.sidePanel(TelegramLoomPlugins.pluginPeer($0.chatInteraction.peerId))) == true }) == true {
            pluginDockOwner = page
            split.setTrailing(pane: pluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: page)
            return true
        }
        plugins?.interface.panels.closeDocked()
        return self.pluginDock == nil
    }

    func selectTab(_ item: LoomPluginContribution) -> Bool {
        guard let page = shell.pluginTabs[item.pluginID + ":" + item.entryID], let index = shell.tabController.index(of: page) else { return false }
        shell.tabController.select(index: index)
        return true
    }

    func refreshPlugins() {
        updatePluginEmptyPage()
        chat?.refreshPluginSurfaces()
        shell.chatList.refreshPluginBadges()
        shell.refreshPluginTabs()
        plugins?.showChatListOverlay(in: shell.chatPage.view)
        updatePluginScreen()
    }

    func updatePluginScreen() {
        let page = pages.controller
        if let chat {
            plugins?.setCurrentScreen("chat", peer: chat.chatInteraction.peerId, view: page.view)
        } else if let info = PeerInfoSession<Context>.binding(page) {
            plugins?.setCurrentScreen("profile", peer: info.peerId, view: page.view)
        } else {
            plugins?.setCurrentScreen("", peer: nil, view: nil)
        }
    }

    private func updatePluginEmptyPage() {
        let pane = plugins?.emptyChat
        if pane?.key != endedPluginEmptyKey { endedPluginEmptyKey = nil }
        let wanted = pane.flatMap { $0.key == endedPluginEmptyKey ? nil : $0 }
        guard wanted?.key != pluginEmptyKey else { return }
        let previous = emptyPage
        if let wanted, let page = LoomScreens.controller("plugin.mount", context: context, native: ["mount": PluginMount(context, item: wanted.item)]) as? LoomScreenController {
            page._frameRect = pages.view.bounds
            PluginMount.binding(page)?.onEnded = { [weak self, weak page] in
                guard let self, let page, pluginEmpty === page else { return }
                endedPluginEmptyKey = wanted.key
                updatePluginEmptyPage()
            }
            (pluginEmptyKey, pluginEmpty) = (wanted.key, page)
        } else {
            (pluginEmptyKey, pluginEmpty) = (nil, nil)
        }
        let current = emptyPage
        guard current !== previous else { return }
        if pages.defaultEmpty === previous { pages.defaultEmpty = current }
        if pages.empty === previous { pages.empty = current }
    }
}

extension AppShell {
    func refreshPluginTabs() {
        guard tabSlots.isInstalled else { return }
        let items = TelegramLoomPlugins.existing(context)?.tabs ?? []
        let keys = items.map { $0.pluginID + ":" + $0.entryID }
        for (key, page) in pluginTabs where !keys.contains(key) {
            if tabController.current === page, let chats = tabSlots.index(of: .chats) { tabController.select(index: chats) }
            if let index = tabController.index(of: page) { tabController.remove(at: index) }
            PluginMount.binding(page)?.release()
            pluginTabs[key] = nil
        }
        for (key, item) in zip(keys, items) where pluginTabs[key] == nil {
            guard let page = LoomScreens.controller("plugin.mount", context: context, native: ["mount": PluginMount(context, item: item)]) as? LoomScreenController else { continue }
            page._frameRect = bounds
            let tab = TabAnimatedItem(.symbol(item.symbolName), controller: page)
            tab.accessibilityTitle = item.title
            tabController.insert(tab: tab, at: tabSlots.index(of: .settings) ?? tabController.count)
            pluginTabs[key] = page
        }
    }
}

final class PluginDockPane: LoomSplitPane {
    let splitPaneSlot: LoomSplitSlot
    private let dismiss: () -> Void

    init(_ view: LoomView, dismiss: @escaping () -> Void) {
        let holder = LoomPlatformView(frame: view.frame)
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
        splitPaneSlot = LoomSplitSlot(holder)
        self.dismiss = dismiss
    }

    func splitPaneDismissOverlay() { dismiss() }
}
