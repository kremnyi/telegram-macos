import InAppSettings
import Localization
import LoomSignalBridge
import NotificationsCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class StartNotifications {
    private let listener: NotificationListener, notifications: AppNotifications
    private let subscriptions = DisposableSet(), read = MetaDisposable()
    let isLocked = ValuePromise(false, ignoreRepeated: true)
    private var locks: Set<PlatformWorkspaceEvent> = [] { didSet { isLocked.set(!locks.isEmpty) } }
    private var observations: [PlatformObservation] = []

    init(_ shared: SharedAccountCore, window: PlatformWindow) {
        let accounts = shared.openAccounts!, requestsAttention = Atomic(value: false)
        let isKeyWindow = { [weak window] in window.map { $0.isKeyWindow && Platform.current.application.isActive } }
        let notifications = AppNotifications(NotificationHost(account: { id in accounts.state?.accounts.first { $0.0 == id }?.1 }, isKeyWindow: { _ in isKeyWindow() },
                                                              requestsAttention: { requestsAttention.with { $0 } }, open: { _ in Platform.current.application.activate(ignoringOtherApps: true) }))
        NotificationListenerHooks.install(NotificationListenerHooks(isKeyWindow: { _ in isKeyWindow() }, deliver: { [weak notifications] in notifications?.deliver($0) }))
        self.notifications = notifications
        subscriptions.add(languageSignal.start(next: { [weak notifications] _ in notifications?.registerCategories() }))
        listener = NotificationListener(accountManager: shared.accountManager, screenLocked: isLocked.get())
        subscriptions.add((appNotificationSettings(accountManager: shared.accountManager) |> deliverOnMainQueue).start(next: { [weak self] settings in
            self?.listener.showNotificationsOutOfFocus = settings.showNotificationsOutOfFocus
            _ = requestsAttention.swap(settings.requestUserAttention)
        }))
        let workspace = Platform.current.workspace
        for (lock, unlock) in [(.screenDidLock, .screenDidUnlock), (.sessionDidResignActive, .sessionDidBecomeActive)] as [(PlatformWorkspaceEvent, PlatformWorkspaceEvent)] {
            observations.append(workspace.observe(lock) { [weak self] in self?.locks.insert(lock) })
            observations.append(workspace.observe(unlock) { [weak self] in self?.locks.remove(lock) })
        }
        if workspace.isScreenLocked == true {
            locks = [.screenDidLock]
            isLocked.set(true)
        }
        subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { [weak self] in self?.follow($0) }))
    }

    deinit {
        subscriptions.dispose()
        read.dispose()
        observations.forEach { $0.cancel() }
    }

    private func follow(_ state: OpenAccounts.State) {
        if state.primary !== listener.activeAccounts.primary { read.set(state.primary.map(DeliveredNotifications.clearRead)) }
        listener.updateAccounts((state.primary, state.accounts.map { ($0.0, $0.1) }))
    }
}
