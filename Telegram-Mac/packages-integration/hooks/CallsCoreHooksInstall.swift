import AppWiring
import CallsUI
import CallVideoLayer
import GroupCallScreenUI
import Metal
import TelegramContext

extension SharedAccountContext: RunningCallHost {}

func installCallUIHooks() {
    installCalls(host: { appDelegate?.sharedApplicationContextValue?.sharedContext }, accountContext: { appDelegate?.accountContext(for: $0) }, activeWindow: { appDelegate?.activeContext(for: nil)?.window }, started: observeAIAssistantCall, isPasscodeLocked: {
        appDelegate?.sharedApplicationContextValue?.notificationManager._lockedValue.passcodeLock ?? false
    }, pickScreen: { devices, microIsOff, context, select in
        presentDesktopCapturerWindow(mode: .screencast, select: { select($0.deviceIdKey(), $1) }, devices: devices, microIsOff: microIsOff, context: context)?.window
    }, makeVideoSource: {
        MTLCreateSystemDefaultDevice() == nil ? CallVideoPictures(frames: $0) as AnyObject : MetalVideoMakeSource(videoStreamSignal: $0)
    }, groupCall: { $0.concrete.getCrossAccountGroupCall() }, groupMinimumSize: { GroupCallTheme.minFullScreenSize }, showGroup: { shared, call in
        if let call = call as? GroupCallContext { applyGroupCallResult(shared.concrete, call) }
    })
}

extension AccountContextProtocol {
    var concrete: AccountContext {
        guard let value = self as? AccountContext else {
            preconditionFailure("call packages are always driven by a concrete AccountContext")
        }
        return value
    }
}

extension SharedAccountContextProtocol {
    var concrete: SharedAccountContext {
        guard let value = self as? SharedAccountContext else {
            preconditionFailure("call packages are always driven by a concrete SharedAccountContext")
        }
        return value
    }
}
