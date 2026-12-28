import ChatCore
import ChatModeTypes
import Foundation
import InputDataUI
import PlatformServices; import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatUI

func runMain(until done: () -> Bool) {
    let limit = Date(timeIntervalSinceNow: 10)
    while !done(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
}

extension ChatHistoryMediaModeTests {
    func testFilesOfASlowFolderKeepTheChatUsable() throws {
        let context = try sharedCardAccount(), look = FileChecks.look, patience = ChatFilePicks.patience
        context.playbackWindow = UITestBootstrap.window()
        let chat = ChatInteraction(chatLocation: .peer(PeerId(6)), context: context), answer = DispatchSemaphore(value: 0), looked = Atomic(value: 0)
        var opened: [String] = []
        chat.presentPreviewSender = { urls, _, _, _ in opened.append(urls.map(\.lastPathComponent).joined(separator: " ")) }
        FileChecks.look = { url in
            XCTAssertFalse(Thread.isMainThread)
            _ = looked.modify { $0 + 1 }
            if url.lastPathComponent == "slow" { answer.wait() }
            return PickedFile(url: url, size: 1, isFolder: false)
        }
        defer {
            for _ in 0 ..< 9 { answer.signal() }
            (FileChecks.look, ChatFilePicks.patience, context.playbackWindow) = (look, patience, nil)
        }
        func paste(_ names: String...) {
            let board: PlatformPasteboard = MemoryPasteboard()
            XCTAssertTrue(board.writeFileURLs(names.map { URL(fileURLWithPath: "/" + $0) }))
            XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: board, chatInteraction: chat, window: context.window))
        }

        ChatFilePicks.patience = 60
        paste("slow", "a")
        paste("b")
        chat.appendText("typed")
        runMain { looked.with { $0 } == 2 }
        XCTAssertEqual(opened, [])
        answer.signal()
        runMain { opened.count == 2 }
        XCTAssertEqual(opened, ["slow a", "b"])
        XCTAssertEqual(looked.with { $0 }, 3)

        for _ in 0 ..< 5 {
            paste("slow")
            XCTAssertTrue(chat.filePicks.cancel())
        }
        XCTAssertFalse(chat.filePicks.cancel())
        paste("c")
        runMain { opened.count == 3 }
        paste("slow")
        chat.update { _ in ChatPresentationInterfaceState(chatLocation: .peer(PeerId(7)), chatMode: .history) }
        XCTAssertFalse(chat.filePicks.cancel())

        ChatFilePicks.patience = 0.05
        paste("slow")
        paste("d")
        runMain { opened.count == 4 }
        XCTAssertEqual(opened.last, "d")
        for _ in 0 ..< 7 { answer.signal() }
        runMain { opened.count == 5 }
        XCTAssertEqual(opened, ["slow a", "b", "c", "d", "slow"])
    }
}
