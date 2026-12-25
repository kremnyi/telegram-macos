import AppWiring
import ChatListUI
import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramContext

final class MainWindow {
    let appearance: WindowAppearance
    let pages: LoomNavigationHost
    private let shell: AppShell<StartContext>
    private let panes: MainPanes<StartContext>

    init(_ context: StartContext, window: PortableWindow, first: LaunchNavigation?) {
        let empty = HiddenChatsCoordinator.emptyPage(context, isPrivate: false)
        let pages = MainPanes<StartContext>.pages(empty, in: window), shell = AppShell(context)
        let panes = MainPanes(context, frame: window.root.bounds, shell: shell, pages: pages, cursor: { _ in "resizeLeftRight" }), columns = panes.columns
        let appearance = WindowAppearance(split: columns.split, pages: pages)
        (self.appearance, self.pages, self.shell, self.panes) = (appearance, pages, shell, panes)
        panes.bind(turnWallpaper: appearance.turnWallpaper)
        panes.installKeys(in: window)
        window.rootController = pages
        context.sharedContext.lock.installShortcut(in: context, for: self)
        installSearch("quick_search", in: window) { [weak context] in _ = context.map { LoomScreens.open("quick.switcher", context: $0) } }
        installSearch("global_search", in: window) { [weak shell] in shell?.focusSearch(animated: true) }
        columns.start()
        columns.split.layout()
        columns.split.view.frame = window.root.bounds
        window.root.addSubview(columns.split.view)
        context.panes = panes
        panes.follow()
        panes.prepare(first)
        panes.open()
        appearance.applyTheme()
        DispatchQueue.main.async { shell.preloadNews() }
    }

    private func installSearch(_ command: String, in window: PortableWindow, open: @escaping () -> Void) {
        let lock = shell.context.sharedContext.lock
        window.set(shortcut: command, with: self) { [weak window] _ in
            guard let window, !lock.state.isLocked, !LoomModals.has(in: window) else { return .rejected }
            open()
            return .invoked
        }
    }

    func showEmptyPage(isPrivate: Bool) { panes.showEmptyPage(isPrivate: isPrivate) }

    func hide(_ isHidden: Bool) { panes.columns.split.view.isHidden = isHidden }

    func close() { panes.columns.split.view.removeFromSuperview() }
}
