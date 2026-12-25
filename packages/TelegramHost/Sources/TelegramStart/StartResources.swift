import DataUsageUI
import Foundation
import FoundationUtils
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramTheme

extension MemoryPressureMonitor {
    convenience init(_ shared: StartShared) {
        self.init(accounts: { [weak shared] in shared }, purge: purgeImageCachesForMemoryPressure, releaseUnused: releaseUnusedBuiltinBackground, restore: restoreReleasedBuiltinBackground)
    }
}

extension StartContext {
    func warnAboutLowDiskSpace() {
        let application = Platform.current.application, center = NotificationCenter.default, isActive = ValuePromise(application.isActive)
        let observers = [PlatformApplicationEvent.didBecomeActive, .didResignActive].map { event in
            center.addObserver(forName: application.notification(event), object: nil, queue: .main) { _ in isActive.set(application.isActive) }
        }
        subscriptions.add(ActionDisposable { observers.forEach(center.removeObserver) })
        subscriptions.add(LowDiskSpace.warn(in: self, when: isActive.get(), freeGigabytes: { [folder = account.basePath] in freeSystemGigabytes(at: folder) }))
    }
}
