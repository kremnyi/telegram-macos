import FeatureScreensUI
import Foundation
import LoomSignalBridge
import LoomUI
@testable import TelegramStart
import XCTest

final class StartRecoveryTests: XCTestCase {
    func testRecoveryRequiresConfirmationAndFinishesOnce() throws {
        StartTheme.install { .standart }
        let site = try XCTUnwrap(URL(string: "https://desktop.telegram.org/"))
        for reset in [false, true] {
            let window = PortableWindow(size: TelegramStart.size)
            var results: [CrashRecoveryResult] = []
            let controller = try XCTUnwrap(CrashRecoveryWindowController(in: window, website: site) { results.append($0) })
            window.show(controller.content)
            let emit = try XCTUnwrap(controller.content.onEmit)
            emit("confirmReset", [])
            emit("reset", [])
            emit("confirmCancel", [])
            emit("confirmReset", [])
            XCTAssertTrue(results.isEmpty)
            if reset {
                emit("reset", [])
                emit("confirmReset", [])
            } else {
                emit("secondary", [])
            }
            XCTAssertEqual(results, [reset ? .resetLocalData : .continueLaunch])
            XCTAssertNil(controller.content.onEmit)
            XCTAssertNil(window.closeInterceptor)
            XCTAssertNil(controller.content.superview)
        }
    }
}
