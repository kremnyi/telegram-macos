import AppWiring
import Foundation
import LoomUI
import XCTest

final class StartImageNamesTests: XCTestCase {
    func testMessagesGetTheIconsOfTheApp() {
        let usual = LoomImageNames.named
        defer { LoomImageNames.named = usual }
        LoomImageNames.named = { _ in nil }

        AppHooks.install { nil }
        for (name, side) in ["Icon_Quote": 10, "Icon_CopyCode": 16, "Icon_Small_Chevron_Down": 16] {
            XCTAssertEqual(LoomImageNames.named(name)?.size, CGSize(width: side, height: side), name)
        }
        XCTAssertNil(LoomImageNames.named("no such icon"))
    }
}
