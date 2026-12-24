import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

package struct NewsPostReactionChip: Equatable {
    package let id: String
    package let reaction: MessageReaction.Reaction
    package let count: String
    package let chosen: Bool
    package let width: CGFloat

    package init(id: String, reaction: MessageReaction.Reaction, count: String, chosen: Bool, width: CGFloat) {
        self.id = id
        self.reaction = reaction
        self.count = count
        self.chosen = chosen
        self.width = width
    }

    package static func id(_ reaction: MessageReaction.Reaction) -> String {
        switch reaction {
        case let .builtin(emoji):
            return "b:" + emoji
        case let .custom(fileId):
            return "c:\(fileId)"
        case .stars:
            return "s"
        }
    }

    package static func reaction(_ id: String) -> MessageReaction.Reaction? {
        if id.hasPrefix("b:") {
            return .builtin(String(id.dropFirst(2)))
        }
        if id.hasPrefix("c:"), let fileId = Int64(id.dropFirst(2)) {
            return .custom(fileId)
        }
        return nil
    }
}

package func newsOrderedReactions(_ reactions: [MessageReaction]) -> [MessageReaction] {
    reactions.enumerated().sorted { lhs, rhs in
        let lhsStars = lhs.element.value == .stars
        let rhsStars = rhs.element.value == .stars
        if lhsStars != rhsStars { return lhsStars }
        if lhs.element.count != rhs.element.count { return lhs.element.count > rhs.element.count }
        return lhs.offset < rhs.offset
    }.map(\.element)
}

package func newsUpdatedReactions(_ message: Message, toggling reaction: MessageReaction.Reaction, limit: Int) -> [UpdateMessageReaction] {
    let selected = (message.effectiveReactions(isTags: false) ?? [])
        .filter { $0.isSelected && $0.value != .stars }
        .sorted { ($0.chosenOrder ?? 0) < ($1.chosenOrder ?? 0) }
        .map(\.value)
    var values = selected
    if let index = values.firstIndex(of: reaction) {
        values.remove(at: index)
    } else {
        values.append(reaction)
        if values.count > max(1, limit) {
            values.removeFirst(values.count - max(1, limit))
        }
    }
    return values.compactMap { value in
        switch value {
        case let .builtin(emoji):
            return .builtin(emoji)
        case let .custom(fileId):
            let file = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
            return .custom(fileId: fileId, file: file)
        case .stars:
            return nil
        }
    }
}

package final class NewsReactionAccessCache {
    private static var sharedAvailable: [AccountRecordId: AvailableReactions] = [:]
    package private(set) static var iconFiles: [Int64: TelegramMediaFile] = [:]
    package private(set) var allowed: [PeerId: PeerAllowedReactions] = [:]
    private var pending = Set<PeerId>()
    package private(set) var available: AvailableReactions?
    private var loadingAvailable = false
    private let disposables = DisposableSet()
    package var loaded: () -> Void = {}

    package init() {}

    deinit {
        disposables.dispose()
    }

    package func canReact(engine: TelegramEngine, peerId: PeerId) -> Bool {
        loadAvailable(engine)
        if let value = allowed[peerId] {
            if case .empty = value { return false }
            return true
        }
        guard pending.insert(peerId).inserted else { return false }
        disposables.add((engine.data.get(TelegramEngine.EngineData.Item.Peer.AllowedReactions(id: peerId)) |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else { return }
            self.pending.remove(peerId)
            self.allowed[peerId] = value.knownValue ?? .all
            self.loaded()
        }))
        return false
    }

    private var customFiles: [Int64: TelegramMediaFile] = [:]
    private var resolving = Set<Int64>()
    private var queuedCustom = Set<Int64>()
    private var fetchedIcons = Set<MediaId>()

    package func iconFile(_ reaction: MessageReaction.Reaction, message: Message, engine: TelegramEngine) -> TelegramMediaFile? {
        let file: TelegramMediaFile?
        switch reaction {
        case .builtin:
            file = available?.reactions.first { $0.value == reaction }?.staticIcon._parse()
        case let .custom(fileId):
            if let known = customFiles[fileId] ?? NewsReactionAccessCache.iconFiles[fileId] {
                customFiles[fileId] = known
                file = known
            } else if let attached = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile {
                customFiles[fileId] = attached
                file = attached
            } else {
                resolve(fileId, engine: engine)
                file = nil
            }
        case .stars:
            file = nil
        }
        if let file {
            NewsReactionAccessCache.iconFiles[file.fileId.id] = file
            prefetch(file, engine: engine)
        }
        return file
    }

    private func resolve(_ fileId: Int64, engine: TelegramEngine) {
        guard !resolving.contains(fileId), queuedCustom.insert(fileId).inserted, queuedCustom.count == 1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let ids = Array(self.queuedCustom)
            self.queuedCustom.removeAll()
            self.resolving.formUnion(ids)
            self.disposables.add((engine.stickers.resolveInlineStickers(fileIds: ids) |> deliverOnMainQueue).startStrict(next: { [weak self] files in
                guard let self else { return }
                self.resolving.subtract(ids)
                guard !files.isEmpty else { return }
                for (id, file) in files {
                    self.customFiles[id] = file
                    self.prefetch(file, engine: engine)
                }
                self.loaded()
            }))
        }
    }

    private func prefetch(_ file: TelegramMediaFile, engine: TelegramEngine) {
        guard fetchedIcons.insert(file.fileId).inserted else { return }
        let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
        disposables.add(fetchedMediaResource(mediaBox: engine.account.postbox.mediaBox, userLocation: .other, userContentType: .sticker, reference: reference).startStrict())
    }

    private func loadAvailable(_ engine: TelegramEngine) {
        guard available == nil, !loadingAvailable else { return }
        loadingAvailable = true
        let account = engine.account.id
        if let shared = NewsReactionAccessCache.sharedAvailable[account] {
            available = shared
        }
        disposables.add((engine.stickers.availableReactions() |> take(1) |> deliverOnMainQueue).startStrict(next: { [weak self] available in
            if let available {
                NewsReactionAccessCache.sharedAvailable[account] = available
            }
            guard let self else { return }
            self.available = available
            self.loaded()
        }))
    }
}

package struct NewsReactionLandingRequest {
    package let chip: String
    package let reaction: MessageReaction.Reaction
    package let from: NSRect?
    package let deadline: Double

    package init(chip: String, reaction: MessageReaction.Reaction, from: NSRect?, deadline: Double) {
        self.chip = chip
        self.reaction = reaction
        self.from = from
        self.deadline = deadline
    }
}
