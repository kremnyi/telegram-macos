#if os(macOS)
import AppKit
import LoomAppKit

typealias CallTestWindow = Window
func callTestWindow() -> Window { Window(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true) }
#else
import InputDataUI

typealias CallTestWindow = PortableWindow
func callTestWindow() -> PortableWindow { PortableWindow(size: CGSize(width: 100, height: 100)) }
#endif
import Foundation
import InAppSettings
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import XCTest
@testable import GroupCallScreenUI

class PushToTalkTestCase: XCTestCase {
    private(set) var window: CallTestWindow!
    private(set) var handler: KeyboardGlobalHandler!
    let settings = ValuePromise<VoiceCallSettings>()
    var pushToTalk: PushToTalk?

    override func setUp() {
        super.setUp()
        window = callTestWindow()
        handler = localHandler()
        addTeardownBlock { [weak self] in self?.handler = nil }
    }

    func localHandler() -> KeyboardGlobalHandler {
        KeyboardGlobalHandler(mode: .local(window, isTyping: { [weak window] in window?.hasEditableTextResponder == true }))
    }

    func press(_ input: PlatformShortcutEvent, elsewhere: Bool = false, on target: KeyboardGlobalHandler? = nil) {
        (target ?? handler).process(input, windowNumber: window.windowNumber + (elsewhere ? 1000 : 0))
    }

    static func settings(_ mode: VoiceChatInputMode, _ key: UInt16) -> VoiceCallSettings {
        VoiceCallSettings.defaultSettings.withUpdatedMode(mode).withUpdatedPushToTalk(.init(keyCodes: [key], otherMouse: [], modifierFlags: [], string: ""))
    }

    func checkHolds(_ cases: [(String, endsHold: Bool, (VoiceChatInputMode) -> Void)]) {
        for (name, endsHold, change) in cases {
            for mode in [VoiceChatInputMode.pushToTalk, .always] {
                let isToggle = mode == .always
                var updates: [PushToTalkEvent] = []
                settings.set(Self.settings(mode, 0))
                pushToTalk = PushToTalk(settings: settings.get(), monitor: handler, spaceMonitor: KeyboardGlobalHandler(mode: .local(nil, isTyping: { false })))
                pushToTalk?.update = { updates.append($0) }
                press(.keyDown(0, isRepeat: false), elsewhere: true)
                press(.keyUp(0), elsewhere: true)
                press(.keyDown(0, isRepeat: false))
                change(mode)
                XCTAssertEqual(updates, isToggle ? [] : endsHold ? [.speaking, .waiting] : [.speaking], "\(name) \(mode)")
                press(.keyDown(0, isRepeat: true))
                press(.keyUp(0), elsewhere: isToggle)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
                XCTAssertEqual(updates, !isToggle ? [.speaking, .waiting] : endsHold ? [] : [.toggle], "\(name) \(mode)")
            }
        }
    }
}
