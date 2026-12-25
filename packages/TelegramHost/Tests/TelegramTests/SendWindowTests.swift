import ChatCore
import EntertainmentUI
import ImageCanvasUI
import InputDataUI
import LoomCore
@_spi(LoomTools) import LoomUI
import Postbox
import PreviewSenderUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import XCTest

final class SendWindowTests: XCTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("send-window-" + UUID().uuidString)
    private static var program: TelegramStart?

    override class func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    private func soon<T>(line: UInt = #line, _ value: () -> T?) throws -> T {
        let end = Date(timeIntervalSinceNow: 30)
        while value() == nil, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        return try XCTUnwrap(value(), line: line)
    }

    private func start() throws -> (window: PortableWindow, context: StartContext) {
        let program = try Self.program ?? TelegramStart(folder: Self.folder, size: TelegramStart.size, warn: { _ in })
        if Self.program == nil { program.start(sample: Self.folder.path) }
        Self.program = program
        return try (program.window, soon { program.context })
    }

    func testTheSendWindowOpensForAChatAndHasItsEmoji() throws {
        let context = try start().context, chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        XCTAssertNotNil(LoomScreens.modal("media.preview_sender", context: context, native: ["interaction": chat]))
        XCTAssertTrue(AppActions.isRegistered(.previewSenderMakeEmojies))
    }

    func testThePhotoEditorOpensItsStickers() throws {
        let (window, context) = try start(), photo = try XCTUnwrap(LoomPictureDrawing(size: CGSize(width: 80, height: 60)).image())
        let editor = try XCTUnwrap(makeImageCanvas(photo, context: context, actions: [], entities: [], options: EditImageCanvasOptions()) { _, _ in } as? LoomScreenModal)
        LoomScreens.present(editor, for: window, style: .sheet.animated(false))
        let view = try soon { editor.screen.loomView }
        view.tap(try soon { view.findTappable("mode-sticker") })
        let panel = try soon { view.popoverAnchor(id: "mode-sticker").flatMap(LoomPopovers.active).flatMap { $0.isShown ? $0.controller : nil } }
        XCTAssertNotNil(EntertainmentPanel.binding(panel)?.interactions)
    }
}
