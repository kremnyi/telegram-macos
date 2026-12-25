import Foundation
import ChatCore
import ChatHistoryModel
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatCompactRows
@testable import ChatDrawnRows
@testable import ChatUI

private final class ModelTile: ChatModelPreviewView {
    var openHandler: (() -> Void)?, fetchHandler: (() -> Void)?, fallbackHandler: (() -> Void)?
    private(set) var path: String?, fileName: String?, request: ChatModelPreviewOpenRequest?

    func open(_ request: ChatModelPreviewOpenRequest) { self.request = request }

    func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: PlatformColor, foregroundColor: PlatformColor, isDark: Bool) {
        (self.path, self.fileName) = (path, fileName)
    }
}

extension ChatHistoryMediaModeTests {
    private func modelMessage(_ name: String = "ring.stl", id: Int64 = 21, text: String = "", hasPicture: Bool = false, isProtected: Bool = false, group: MessageGroupInfo? = nil, peer: TelegramUser) -> Message {
        var file = localTestFile(id, mime: "model/stl", attributes: [.FileName(fileName: name)])
        if hasPicture { file = file.withUpdatedPreviewRepresentations(localTestPhoto(id + 1).representations) }
        return makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(id)), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group,
                                   timestamp: 1_800_000_000, flags: isProtected ? [.Incoming, .CopyProtected] : [.Incoming], author: peer, text: text, media: [file], peers: SimpleDictionary([peer.id: peer]))
    }

    private func modelEntry(_ message: Message, _ render: ChatItemRenderType = .bubble) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    private func modelRow(_ message: Message, _ render: ChatItemRenderType = .bubble, width: CGFloat = 460, _ interaction: ChatInteraction) throws -> ChatCompactAttachmentItem {
        ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { name, _, size in name?.hasSuffix(".stl") == true && size == 4096 }))
        return try XCTUnwrap(ChatCompactAttachmentItem.make(CGSize(width: width, height: 0), entry: modelEntry(message, render), interaction: interaction, presentation: theme))
    }

    private func drawnFile(_ drawn: ChatLoomDrawnAudio?) throws -> LoomRecord {
        let admission = try XCTUnwrap(drawn).admit(key: 3, prefix: "scope/3.1", palette: 9, registry: LoomHostText(limit: 64, costLimit: 1 << 20), images: ChatLoomBubbleImages(limit: 16), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20)
        guard case let .registered(row) = admission, case let .record(record) = row.value, case let .record(body)? = record["audio"] else { return try XCTUnwrap(nil) }
        return body
    }

    private func tileHeight(_ body: LoomRecord) -> Double? {
        guard case let .record(model)? = body["model"] else { return nil }
        return model["h"]?.asDouble
    }

    func testPreviewableModelFileKeepsItsFileRowInsteadOfASummaryBubble() throws {
        ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, _, _ in fileName == "ring.stl" }))
        try cardContext { _, peer, interaction in
            let model = localTestFile(21, mime: "model/stl", attributes: [.FileName(fileName: "ring.stl")])
            XCTAssertTrue(ChatModelPreviewHooks.canPreview(model))
            let entry = bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [model]))
            XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
        }
    }

    func testAModelStandsAboveItsFile() throws {
        try cardContext { _, peer, interaction in
            for render: ChatItemRenderType in [.bubble, .list] {
                for hasPicture in [false, true] {
                    let side: CGFloat = hasPicture ? 70 : 40, name = "\(render) \(hasPicture)"
                    let row = try modelRow(modelMessage(hasPicture: hasPicture, peer: peer), render, interaction), plain = try modelRow(modelMessage("ring.zip", hasPicture: hasPicture, peer: peer), render, interaction)
                    let model = try drawnFile(row.audioRow(width: 460, live: nil)), file = try drawnFile(plain.audioRow(width: 460, live: nil))
                    XCTAssertEqual(row.contentFrame.size, CGSize(width: 320, height: 248 + side), name)
                    XCTAssertEqual(plain.contentFrame.height, side, name)
                    XCTAssertEqual(tileHeight(model), 240, name)
                    XCTAssertNil(tileHeight(file), name)
                    XCTAssertEqual(model["top"]?.asDouble, 248, name)
                    XCTAssertEqual(file["top"]?.asDouble, 0, name)
                    XCTAssertEqual(try XCTUnwrap(model["ay"]?.asDouble), try XCTUnwrap(file["ay"]?.asDouble) + 248, name)
                    XCTAssertEqual(model["ax"], file["ax"], name)
                    if render == .bubble { XCTAssertGreaterThanOrEqual(row.stampFrame.minY, row.contentFrame.minY + 248, name) }
                    XCTAssertEqual(row.accessibilityLabel, plain.accessibilityLabel?.replacingOccurrences(of: "ring.zip", with: "ring.stl"), name)
                    XCTAssertEqual(row.accessibilityValue, plain.accessibilityValue, name)
                }
            }
        }
    }

    func testAModelGetsSmallerInANarrowChatAndNeverTallerThanItsLimit() throws {
        try cardContext { _, peer, interaction in
            let narrow = try modelRow(modelMessage(peer: peer), width: 260, interaction), width = narrow.contentFrame.width
            XCTAssertLessThan(width, 320)
            XCTAssertEqual(tileHeight(try drawnFile(narrow.audioRow(width: 260, live: nil))), Double((width * 0.75).rounded(.down)))
            XCTAssertEqual(narrow.contentFrame.height, (width * 0.75).rounded(.down) + 48)
            let wide = try modelRow(modelMessage(text: String(repeating: "A ring for the exhibition. ", count: 12), peer: peer), width: 700, interaction)
            XCTAssertGreaterThan(wide.contentFrame.width, 320)
            XCTAssertEqual(tileHeight(try drawnFile(wide.audioRow(width: 700, live: nil))), 240)
        }
    }

    func testModelsOfAnAlbumStayFiles() throws {
        try cardContext { _, peer, interaction in
            let group = MessageGroupInfo(stableId: 77), entries = [31, 32].map { modelEntry(modelMessage(id: $0, group: group, peer: peer)) }
            _ = try modelRow(modelMessage(peer: peer), interaction)
            let album = try XCTUnwrap(ChatCompactGroupedAudioItem.make(CGSize(width: 460, height: 0), entry: .groupedPhotos(entries, groupInfo: group), interaction: interaction, presentation: theme))
            let slots = try XCTUnwrap(try drawnFile(album.audioRow(width: 460, live: nil))["slots"]?.asList)
            XCTAssertEqual(slots.count, 2)
            for case let .record(slot) in slots {
                XCTAssertNil(slot["model"])
                XCTAssertEqual(slot["top"]?.asDouble, 0)
            }
        }
    }

    func testTheTileFollowsTheFileOfItsRow() throws {
        try cardContext { context, peer, interaction in
            LoomNativeSlots.register("model.preview.bubble") { (_: Void) in LoomViewSlot(LoomView(document: Document(nodes: [])), owner: ModelTile()) }
            let root = LoomView(document: Document(nodes: []), rendersInitially: false), rows = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all)), token = NSObject()
            ChatLoomDrawnAudioLive.install(on: root, owner: rows, context: context)
            let live = try XCTUnwrap(ChatLoomDrawnAudioLive.live(for: rows))
            let message = modelMessage(isProtected: true, peer: peer), file = try XCTUnwrap(message.media.first as? TelegramMediaFile), row = try modelRow(message, interaction)
            rows.rowItem = { _ in row }
            let ink = row.parameters.presentation.grayText, source = live.modelSource(message, file: file, ink: ink)
            XCTAssertNil(rows.mediaControl(source: source, size: CGSize(width: 320, height: 240)))
            rows.begin(token, key: 3, revision: 1, palette: 9, candidate: row.audioRow(width: 460, live: live).map { .audio($0) } ?? .hosted)
            guard case let .record(record)? = rows.registration(for: 3)?.value, case let .record(body)? = record["audio"], case let .record(model)? = body["model"] else { return XCTFail("no tile") }
            XCTAssertEqual(model["s"], .string(source))

            let control = try XCTUnwrap(rows.mediaControl(source: source, size: CGSize(width: 320, height: 240)) as? ChatLoomModelPreview), tile = control.preview as? ModelTile
            XCTAssertEqual(tile?.fileName, "ring.stl")
            XCTAssertNil(tile?.path)
            tile?.openHandler?()
            XCTAssertNil(tile?.request)
            XCTAssertEqual(control.hitPolicy, .view)
            interaction.update(animated: false) { $0.withSelectionState() }
            XCTAssertEqual(control.hitPolicy, .none)
            interaction.update(animated: false) { $0.withoutSelectionState() }

            let bytes = Data("solid ring".utf8)
            context.account.postbox.mediaBox.storeResourceData(file.resource.id, data: bytes)
            let deadline = Date(timeIntervalSinceNow: 20)
            while tile?.path == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
            XCTAssertEqual(try tile?.path.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }, bytes)
            tile?.openHandler?()
            XCTAssertEqual(tile?.request?.fileName, "ring.stl")
            XCTAssertEqual(tile?.request?.canOpenExternally, false)
            XCTAssertNil(tile?.request?.saveAs)

            let edited = try XCTUnwrap(modelMessage("ring.stl", id: 22, peer: peer).media.first as? TelegramMediaFile)
            XCTAssertNotEqual(live.modelSource(message, file: edited, ink: ink), source)
            XCTAssertNotEqual(live.modelSource(message, file: file, ink: .red), source)
            rows.end(token)
            XCTAssertNil(rows.mediaControl(source: source, size: CGSize(width: 320, height: 240)))
        }
    }
}
