import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices
#if os(Linux)
import PlatformLinux
#endif

final class StartShareSurface: PlatformVideoSurface {
    let view = LoomHostView()
    private let lock = NSLock()
    private var newest: LoomPixelImage??

    static func install() {
        #if os(Linux)
        LinuxX11ScreenSharing.hostSurface = {
            let surface = StartShareSurface()
            return (surface.view, surface)
        }
        #endif
    }

    init() {
        view.layer?.contentsGravity = .resizeAspect
    }

    func show(_ frame: PlatformVideoFrame) { present(frame.image?.cgImage) }

    func clear() { present(nil) }

    private func present(_ image: LoomPixelImage?) {
        let isAwaited = lock.withLock {
            defer { newest = .some(image) }
            return newest != nil
        }
        guard !isAwaited else { return }
        DispatchQueue.main.async { [self] in
            view.layer?.contents = lock.withLock {
                defer { newest = nil }
                return newest ?? nil
            }
        }
    }
}
