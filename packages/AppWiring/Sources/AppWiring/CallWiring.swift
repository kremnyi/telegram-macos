import CallVideoLayer
import CallsUI
import ChatCore
import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia

public protocol RunningCallHost: PhoneCallScreenHost {
    var devicesContext: DevicesContext { get }
    func getCrossAccountCallSession() -> PCallSession?
    func showCall(with session: PCallSession)
    func removeCall(_ session: PCallSession)
}

public func installCalls(host: @escaping () -> (any RunningCallHost)?, accountContext: @escaping (AccountRecordId) -> (any AccountContextProtocol)?, activeWindow: @escaping () -> PlatformWindow?,
                         started: @escaping (PCallSession) -> Void = { _ in }, isPasscodeLocked: @escaping () -> Bool = { false },
                         pickScreen: @escaping (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (String, Bool) -> Void) -> PlatformWindow? = { _, _, _, _ in nil },
                         makeVideoSource: @escaping (Signal<CallVideoPictures.Frame, NoError>) -> AnyObject? = { CallVideoPictures(frames: $0) },
                         groupCall: @escaping (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)? = PhoneCallUIHooks.placeholder.getCrossAccountGroupCall,
                         groupMinimumSize: @escaping () -> CGSize = PhoneCallUIHooks.placeholder.groupCallMinFullScreenSize,
                         showGroup: @escaping (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void = PhoneCallUIHooks.placeholder.applyGroupCallResult) {
    installCallsCoreHooks(CallsCoreHooks(presentScreenCapturePicker: pickScreen, showCall: {
        host()?.showCall(with: $0)
        started($0)
    }, removeCall: { host()?.removeCall($0) }, accountContext: accountContext, activeWindow: activeWindow, devicesContext: { _ in
        guard let host = host() else { preconditionFailure("calls need a RunningCallHost") }
        return host.devicesContext
    }, notice: { showCallNotice($1, $2, for: $0, onResult: $3) }, isCallVideoOptimized: { CallVideoTuning.isOptimized }, makeVideoSource: makeVideoSource, streamPlayer: LiveMediaPartsPlayer.self))
    PhoneCallUIHooks.install(PhoneCallUIHooks(getCrossAccountCallSession: { ($0 as? any RunningCallHost)?.getCrossAccountCallSession() }, getCrossAccountGroupCall: groupCall,
                                              groupCallMinFullScreenSize: groupMinimumSize, applyGroupCallResult: showGroup, isPasscodeLocked: isPasscodeLocked))
    CallsLoomScreens.register()
}

public extension ChatNavigationHooks {
    mutating func connectCalls() {
        startPhoneCall = { context, peerId, isVideo in
            (phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).start(next: { applyUIPCallResult(context, $0) })
        }
    }
}

public extension LoomAppDataAccountHooks {
    mutating func connectCalls(_ context: any AccountContextProtocol) {
        redial = { [weak context] peerId, messageId, conference in
            context.map { CallHistory.redial(context: $0, peerId: peerId, messageId: messageId, conference: conference) } ?? .fail("failed")
        }
    }
}

public extension [CallSessionManagerImplementationVersion] {
    static var supported: Self {
        OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { CallSessionManagerImplementationVersion(version: $0.version, supportsVideo: $0.supportsVideo) }
    }
}
