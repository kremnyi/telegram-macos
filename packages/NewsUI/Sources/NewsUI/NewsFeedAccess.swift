@_exported import NewsFeed
import HiddenChats
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func isNewsFeedEnabled(context: any AccountContextProtocol) -> Bool {
    return isNewsFeedEnabled(appConfiguration: context.appConfiguration, isPremium: context.isPremium)
}

public func newsFeedEnabled(context: any AccountContextProtocol) -> Signal<Bool, NoError> {
    let live = newsFeedEnabled(engine: context.engine, peerId: context.peerId)
    let current: Signal<Bool, NoError> = deferred {
        return .single(isNewsFeedEnabled(context: context))
    }
    return (current |> then(live))
    |> distinctUntilChanged
}

func makeNewsFeedService(context: any AccountContextProtocol) -> any NewsFeedService {
    return EngineNewsFeedService(engine: context.engine, visibility: {
        HiddenChatsContext.context(for: context.account).visibility |> map { visibility in { visibility.isVisible($0) } }
    })
}
