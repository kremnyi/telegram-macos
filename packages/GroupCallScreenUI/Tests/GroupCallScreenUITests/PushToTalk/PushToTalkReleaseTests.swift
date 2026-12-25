import XCTest
import PlatformServices
import InAppSettings
import SwiftSignalKit
import TelegramCallsCore
@testable import GroupCallScreenUI

private extension PlatformShortcutEvent {
    static func modifierChanged(_ value: PushToTalkValue.ModifierFlag, isPressed: Bool) -> Self {
        .modifierChanged(keyCode: value.keyCode, flags: value.flag, isPressed: isPressed)
    }
}

final class PushToTalkReleaseTests: PushToTalkTestCase {
    func testInterruptedShortcutRecordingDiscardsThePartialBinding() {
        var results: [PushToTalkValue?] = []
        for key: UInt16 in [0, 1] {
            handler.recordShortcut { results.append($0) }
            press(.keyDown(key, isRepeat: false))
            if key == 0 { NotificationCenter.default.post(name: Platform.current.application.notification(.windowDidResignKey), object: window) }
            press(.keyUp(key))
        }
        XCTAssertEqual(results, [nil, PushToTalkValue(keyCodes: [1], otherMouse: [], modifierFlags: [], string: "")])
    }

    func testShiftSpaceTogglesOnlyOnceInTheCallWindow() {
        let shift = PushToTalkValue.ModifierFlag(keyCode: 56, flag: PlatformModifierFlags.shift.rawValue)
        let binding = PushToTalkValue(keyCodes: [49], otherMouse: [], modifierFlags: [shift], string: "⇧⎵")
        let settings = VoiceCallSettings.defaultSettings.withUpdatedMode(.always).withUpdatedPushToTalk(binding)
        let spaceHandler = localHandler()
        let pushToTalk = PushToTalk(settings: .single(settings), monitor: handler, spaceMonitor: spaceHandler)
        var updates: [PushToTalkEvent] = []
        pushToTalk.update = { updates.append($0) }

        press(.modifierChanged(shift, isPressed: true))
        press(.keyDown(49, isRepeat: false))
        press(.keyDown(49, isRepeat: false), on: spaceHandler)
        press(.modifierChanged(keyCode: 56, flags: 0, isPressed: false))
        press(.keyUp(49))
        press(.keyUp(49), on: spaceHandler)
        XCTAssertEqual(updates, [.toggle])
        _ = pushToTalk
    }

    func testOverlappingBindingAndSpaceHoldsStaySpeakingUntilBothRelease() {
        let spaceHandler = localHandler()
        var updates: [PushToTalkEvent] = []
        let pushToTalk = PushToTalk(settings: .single(Self.settings(.pushToTalk, 0)), monitor: handler, spaceMonitor: spaceHandler)
        pushToTalk.update = { updates.append($0) }

        press(.keyDown(0, isRepeat: false))
        press(.keyDown(49, isRepeat: false), on: spaceHandler)
        XCTAssertEqual(updates, [.speaking])

        press(.keyUp(0))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(updates, [.speaking])

        press(.keyUp(49), on: spaceHandler)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(updates, [.speaking, .waiting])
        _ = pushToTalk
    }

    func testHoldEndsOnceInBothModes() {
        func post(_ event: PlatformApplicationEvent, _ object: Any? = nil) -> (VoiceChatInputMode) -> Void {
            { _ in NotificationCenter.default.post(name: Platform.current.application.notification(event), object: object) }
        }
        checkHolds([
            ("unrelated setting", false, { self.settings.set(Self.settings($0, 0).withUpdatedNoiseSuppression(false)) }),
            ("binding", true, { self.settings.set(Self.settings($0, 1)) }),
            ("mode", true, { self.settings.set(Self.settings($0 == .always ? .pushToTalk : .always, 0)) }),
            ("disabled", true, { _ in self.settings.set(Self.settings(.none, 0)) }),
            ("removed", true, { _ in self.pushToTalk = nil }),
            ("window focus", true, post(.windowDidResignKey, window)),
            ("application focus", true, post(.didResignActive)),
        ])
    }
}
