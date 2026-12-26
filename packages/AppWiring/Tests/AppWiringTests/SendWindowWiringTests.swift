import AppWiring
import ChatCore
import ChatHistoryModel
import FeatureNavigation
import Foundation
import ImageCanvasUI
import InputDataUI
import LoomUI
import PreviewSenderUI
import TelegramContext
import TelegramTheme
import XCTest

final class SendWindowWiringTests: WiringTestCase {
    private func start() throws -> WiredAccount {
        AppHooks.install { nil }
        installEntertainment()
        return try account()
    }

    func testTheSendWindowOpensForAChatAndHasItsEmoji() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        XCTAssertNotNil(LoomScreens.modal("media.preview_sender", context: context, native: ["interaction": chat]))
        XCTAssertNotNil(AppActions.perform(.previewSenderMakeEmojies, context, theme) ?? nil)
    }

    func testTheEffectHintFitsWithoutRecentEffects() throws {
        let context = try start()
        func size(_ title: String) throws -> CGSize {
            try XCTUnwrap(PreviewSenderChatHooks.shared.makeMessageEffectsPanel(context, context.peerId, [], [], nil, theme, title, {}, { _, _ in })).frame.size
        }
        let short = try size("Add"), full = try size("Add an animation effect")
        XCTAssertGreaterThan(full.width, short.width)
        XCTAssertEqual(full.height, short.height)
    }

    func testTheSendWindowTakesTheTextOfTheChatAndGivesItBack() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        _ = chat.appendText("caption")
        let composer = try XCTUnwrap(AttachmentComposer(LoomScreenArguments(account: context, native: ["interaction": chat])))
        XCTAssertEqual(chat.presentation.effectiveInput.inputText, "")
        composer.close()
        XCTAssertEqual(chat.presentation.effectiveInput.inputText, "caption")
    }

    func testThePhotoEditorIsConnectedAndHasItsStickers() throws {
        let context = try start(), photo = URL(fileURLWithPath: "/photo.jpg"), edited = OpaqueEditedImageData(EditedImageData(originalUrl: photo))
        XCTAssertEqual(PreviewSenderImageEditorHooks.shared.originalUrl(edited), photo)
        XCTAssertNotNil(AppActions.perform(.imageCanvasMakeStickerPicker, context, false) ?? nil)
    }
}
