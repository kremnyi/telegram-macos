import ChatMessageContent
import InputDataUI
import LoomStore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public protocol AppAccountContext: AccountContextProtocol, DiceCacheContextProviding, LoomUIContextProviding {
    var loomAppData: LoomAppDataAccountBackend { get }
    var loomStore: LoomStore { get }
    var mediaContentSettings: ValuePromise<ContentSettingsConfiguration> { get }
    func updateGlobalPeer()
}
