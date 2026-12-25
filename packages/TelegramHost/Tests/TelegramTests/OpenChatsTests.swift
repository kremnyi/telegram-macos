import ChatCore
import ChatModeTypes
import ChatUI
import Foundation
import IsolatedProcess
import LoomUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore
@testable import TelegramStart
import TelegramUtils
import XCTest

final class OpenChatsTests: XCTestCase {
    private struct OpenedChat {
        weak var page: LoomScreenHost?
        weak var chat: ChatController<StartContext>?
        weak var view: ChatControllerView?
        weak var history: ChatLoomHistoryModel?

        var isGone: Bool { page == nil && chat == nil && view == nil && history == nil }
    }

    private static let alice = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_002))
    private static let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_100))
    private static let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_200))
    private static var started: TelegramStart?

    func testAChatTakesThePlaceOfTheOneBeforeAndNothingOfThatStays() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testAChatTakesThePlaceOfTheOneBeforeAndNothingOfThatStays") }
        let usual = Platform.current, folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer {
            Platform.install(usual)
            try? FileManager.default.removeItem(at: folder)
        }
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent())))
        let start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size, warn: { _ in }), beforeTheAccount = start.window.rootController
        Self.started = start
        start.start(first: "chat.screen", state: ["peerId": .int(Int(Self.alice.toInt64()))], sample: folder.path)
        XCTAssertTrue(wait { start.window.rootController !== beforeTheAccount })
        let pages = try XCTUnwrap(start.window.rootController as? LoomNavigationHost)
        XCTAssertTrue(wait { self.chat(in: pages) != nil })
        let context = try XCTUnwrap(chat(in: pages)).context

        var opened = [seen(in: pages)]
        for peer in [Self.group, Self.channel, Self.alice] {
            context.openChat(.peer(peer), animated: false)
            XCTAssertTrue(wait { self.chat(in: pages)?.chatLocation.peerId == peer }, "\(peer) did not open")
            opened.append(seen(in: pages))
        }

        XCTAssertEqual(pages.stack.count, 2)
        XCTAssertTrue(wait { opened.dropLast().allSatisfy(\.isGone) }, "\(opened.dropLast())")
        XCTAssertNotNil(opened.last?.chat)
    }

    private func chat(in pages: LoomNavigationHost) -> ChatController<StartContext>? { ChatController<StartContext>.binding(pages.controller) }

    private func seen(in pages: LoomNavigationHost) -> OpenedChat {
        let chat = chat(in: pages)
        return OpenedChat(page: pages.controller, chat: chat, view: chat?.genericView, history: chat?.chatHistory)
    }

    private func runAlone(_ test: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["TelegramTests.OpenChatsTests/" + test]
        process.environment = ProcessInfo.processInfo.environment.merging(["TELEGRAM_TEST_ALONE": "1"]) { $1 }
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the app failed in its own process")
    }

    private func wait(until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 60)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }
}
