import AppKit
import InAppSettings
import LoomAppKit
import PlatformServices
import XCTest
@testable import GroupCallScreenUI

final class PushToTalkReleaseMacTests: PushToTalkTestCase {
    func testNativeModifierEvents() {
        for (code, flag) in [(54, .command), (55, .command), (56, .shift), (57, .capsLock), (58, .option), (59, .control), (60, .shift), (61, .option), (62, .control), (63, .function)] as [(UInt16, NSEvent.ModifierFlags)] {
            let binding = PushToTalkValue(keyCodes: [], otherMouse: [], modifierFlags: [.init(keyCode: code, flag: flag.rawValue)], string: "")
            var changes: [PushToTalkHold.Change] = []
            handler.setHandler(binding) { changes.append($0) }
            for flags in [[], flag, []] {
                NSApplication.shared.sendEvent(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
            }
            XCTAssertEqual(changes, [.began, .ended(.init(keyCodes: binding.keyCodes, otherMouse: binding.otherMouse, modifierFlags: binding.modifierFlags.map { .init(keyCode: $0.keyCode, flag: $0.flag) }, string: binding.string), isCancelled: false)], "\(code)")
        }
    }

    func testTypingDoesNotStartAHold() {
        let space = PushToTalkValue(keyCodes: [49], otherMouse: [], modifierFlags: [], string: "")
        var changes: [PushToTalkHold.Change] = []
        handler.setHandler(space) { changes.append($0) }
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(field)

        XCTAssertTrue(window.makeFirstResponder(field))
        press(.keyDown(49, isRepeat: false))
        press(.keyUp(49))
        XCTAssertEqual(changes, [])

        XCTAssertTrue(window.makeFirstResponder(nil))
        press(.keyDown(49, isRepeat: false))
        XCTAssertTrue(window.makeFirstResponder(field))
        press(.keyUp(49))
        XCTAssertEqual(changes, [.began, .ended(.init(keyCodes: space.keyCodes, otherMouse: space.otherMouse, modifierFlags: [], string: space.string), isCancelled: false)])
    }

    func testHoldEndsOnceWhenTheMacSleepsOrTheSessionSwitches() {
        let center = NSWorkspace.shared.notificationCenter
        checkHolds([
            ("sleep", true, { _ in center.post(name: NSWorkspace.willSleepNotification, object: nil) }),
            ("screen sleep", true, { _ in center.post(name: NSWorkspace.screensDidSleepNotification, object: nil) }),
            ("session switch", true, { _ in center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil) }),
        ])
    }
}
