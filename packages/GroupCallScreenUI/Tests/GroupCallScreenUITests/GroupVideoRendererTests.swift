import LoomUI
import PlatformServices
import TelegramCallsCore
import XCTest
@testable import GroupCallScreenUI

final class GroupVideoRendererTests: XCTestCase {
    private var previous: PlatformServicing!
    private let windows = HeadlessWindows()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        Platform.install(Platform.headless(windows: windows))
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    func testACoveredTilePausesAndRespectsOcclusion() {
        var paused: [Bool] = []
        var sizes: [CGSize] = []
        let content = LoomHostView(frame: .zero)
        let host = LoomHostView(frame: .zero)
        host.addSubview(content)
        let renderer = GroupCallVideoRenderer(videoView: PresentationCallVideoView(
            holder: NSObject(), view: host, setVideoContentMode: { _ in }, setOnIsMirroredUpdated: { _ in }, setIsPaused: { paused.append($0) }, renderToSize: { size, _ in sizes.append(size) }))
        let tile = CGSize(width: 320, height: 180), portrait = CGSize(width: 180, height: 320)
        for size in [tile, tile, portrait] { renderer.updateLayout(size: size) }
        XCTAssertEqual(sizes, [tile, portrait])
        XCTAssertEqual(content.frame, CGRect(origin: .zero, size: portrait))

        let window = callTestWindow()
        windows.update(window) { $0.isVisible = true }
        renderer.observeOcclusion(of: window)
        XCTAssertEqual(paused, [])
        renderer.isCovered = true
        XCTAssertEqual(paused, [true])
        windows.update(window) { $0.isVisible = false }
        renderer.isCovered = false
        XCTAssertEqual(paused, [true])
        windows.update(window) { $0.isVisible = true }
        XCTAssertEqual(paused, [true, false])
        windows.update(window) { $0.isVisible = false }
        renderer.observeOcclusion(of: nil)
        XCTAssertEqual(paused, [true, false, true, false])
        XCTAssertEqual(windows.observationCount(of: window), 0)
    }

    func testAMirroredCameraIsReportedOnce() {
        var report: ((Bool) -> Void)?
        var mirrored: [Bool] = []
        let renderer = GroupCallVideoRenderer(videoView: PresentationCallVideoView(
            holder: NSObject(), view: LoomHostView(frame: .zero), setVideoContentMode: { _ in }, setOnIsMirroredUpdated: { report = $0 }, setIsPaused: { _ in }, renderToSize: { _, _ in }))
        renderer.onMirrored = { mirrored.append($0) }
        for isMirrored in [true, true, false] { report?(isMirrored) }
        XCTAssertEqual(mirrored, [true, false])
    }
}
