import TelegramCallsCore
#if canImport(TgVoipWebrtc)
import TgVoipWebrtc

public extension VideoSourceMac {
    var isScreencast: Bool { self is DesktopCaptureSourceMac || (self as? CameraCaptureDevice)?.device.capturesMuxedMedia == true }
}
#endif

enum GroupCallScreenSources {
    static func first(preferring key: String?) -> String? {
        #if canImport(TgVoipWebrtc)
        let screens = DesktopCaptureSourceManagerMac(_s: ()).list()
        let windows = DesktopCaptureSourceManagerMac(_w: ()).list()
        return (screens.first { $0.uniqueKey() == key } ?? windows.first { $0.uniqueKey() == key } ?? screens.first)?.deviceIdKey()
        #else
        return nil
        #endif
    }
}
