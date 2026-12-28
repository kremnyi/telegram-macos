import AppAnalytics
import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import PlatformServices
import SwiftSignalKit
import TelegramContext

public final class ChatFilePicks {
    private final class Pick {
        let work = MetaDisposable(), cancelled: () -> Void, deliver: ([PickedFile?]) -> Void
        var files: [PickedFile?]?, isLate = false

        init(cancelled: @escaping () -> Void, deliver: @escaping ([PickedFile?]) -> Void) { (self.cancelled, self.deliver) = (cancelled, deliver) }
    }

    public static var patience = 2.0
    private var picks: [Pick] = []

    public init() {}

    deinit { cancel() }

    public func add(_ urls: [URL], for window: PlatformWindow, cancelled: @escaping () -> Void, deliver: @escaping ([PickedFile?]) -> Void) {
        let pick = Pick(cancelled: cancelled, deliver: deliver)
        picks.append(pick)
        let checked = pickedFiles(urls) |> deliverOnMainQueue |> beforeNext { pick.files = $0 } |> afterDisposed { [weak self] in
            if pick.files == nil { self?.cancel() }
        }
        pick.work.set(pendingToast(checked, for: window, delay: 0.3, shouldPresent: { [weak self] in self?.picks.first === pick }).start(next: { [weak self] _ in self?.deliver() }))
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            pick.isLate = true
            self?.deliver()
        }
    }

    @discardableResult
    public func cancel() -> Bool {
        let stopped = picks
        picks.removeAll()
        for pick in stopped {
            pick.work.dispose()
            pick.cancelled()
        }
        return !stopped.isEmpty
    }

    private func deliver() {
        while let index = picks.firstIndex(where: { $0.files != nil }), picks[..<index].allSatisfy(\.isLate), let files = picks[index].files {
            picks.remove(at: index).deliver(files)
        }
    }
}

public extension ChatInteraction {
    func pickFiles(_ urls: [URL], journey: AnalyticsMediaJourney? = nil, then: @escaping ([URL]) -> Void) {
        guard !urls.isEmpty else {
            journey?.fail(.emptySelection)
            return
        }
        filePicks.add(urls, for: context.window, cancelled: { journey?.discard() }) { [context] files in
            let read = files.compactMap { $0 }.filter { !$0.isEmpty }, refused = zip(urls, files).filter { $1?.isEmpty != false }.map { (url: $0, file: $1) }
            let large = read.filter { AppActions.perform(.featureFileSizeLimitExceed, context, $0.size) == false }
            let fits = read.filter { !large.contains($0) }.map(\.url)
            let blocker: AnalyticsMediaJourney.Spec.LastBlocker = large.isEmpty ? .fileUnavailable : .sizeLimit
            if fits.isEmpty { journey?.fail(blocker) } else if fits.count < urls.count { journey?.blocked(blocker) }
            then(fits)
            for text in refusedFilesTexts(refused) { LoomAppUI.infoAbove(text, for: context.window) }
            if let large = large.last { AppActions.perform(.featureShowFileLimit, context, large.size) }
        }
    }
}
