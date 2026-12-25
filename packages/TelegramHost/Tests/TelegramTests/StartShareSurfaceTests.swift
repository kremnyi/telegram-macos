import LoomCore
import LoomUI
import PlatformServices
@testable import TelegramStart
import XCTest
#if os(Linux)
import PlatformLinux
#endif

final class StartShareSurfaceTests: XCTestCase {
    private func frame(light: UInt8) throws -> PlatformVideoFrame {
        try XCTUnwrap(PlatformVideoFrame(width: 2, height: 2, planes: [light, light, light, light, 128, 128]))
    }

    private func finishDelivery() {
        let delivered = expectation(description: "The main queue is empty")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 10)
    }

    func testOnlyTheNewestPictureReachesTheViewAndClearRemovesIt() throws {
        let surface = StartShareSurface(), layer = try XCTUnwrap(surface.view.layer)
        var changes = 0
        layer.didChangeContents = { changes += 1 }
        XCTAssertEqual(layer.contentsGravity, .resizeAspect)
        surface.show(try frame(light: 16))
        surface.show(try frame(light: 235))
        XCTAssertNil(layer.contents)
        finishDelivery()
        let picture = try XCTUnwrap(layer.contents as? LoomPixelImage)
        XCTAssertEqual([picture.width, picture.height, changes], [2, 2, 1])
        XCTAssertEqual(picture.pixels, [UInt8](repeating: 255, count: 16))
        surface.show(try frame(light: 16))
        surface.clear()
        finishDelivery()
        XCTAssertNil(layer.contents)
        XCTAssertEqual(changes, 2)
    }

    #if os(Linux)
    func testTheScreenListOfX11GetsAViewForEveryPreview() throws {
        StartShareSurface.install()
        let make = try XCTUnwrap(LinuxX11ScreenSharing.hostSurface), first = try XCTUnwrap(make()), second = try XCTUnwrap(make())
        XCTAssertTrue(first.content is LoomHost)
        XCTAssertFalse(first.content === second.content)
        XCTAssertTrue((first.frames as? StartShareSurface)?.view === first.content)
    }
    #endif
}
