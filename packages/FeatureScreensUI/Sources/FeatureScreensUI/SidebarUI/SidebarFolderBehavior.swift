import Postbox
import TelegramCore

func sidebarMenuAddingPeers(_ data: ChatListFilterData, peerIds: [PeerId], limit: Int, keepsUnlisted: (PeerId) -> Bool = { _ in false }) -> ChatListFilterData {
    var data = data
    let existing = data.includePeers.peers, selected = Set(peerIds)
    let unlisted = existing.filter { keepsUnlisted($0) && !selected.contains($0) }
    data.includePeers.setPeers(Array(peerIds.uniqueElements.prefix(max(limit, existing.count) - unlisted.count)) + unlisted)
    data.excludePeers.removeAll(where: data.includePeers.peers.contains)
    return data
}
