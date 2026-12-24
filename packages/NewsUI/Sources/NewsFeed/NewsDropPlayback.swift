import Foundation

package struct NewsDropPlayback<Tint: Equatable> {
    package struct Request: Equatable {
        package let size: CGSize
        package let scale: Int
        package let tint: Tint
        package var heldFrame: Int32?
    }

    private var configured: Request?
    package private(set) var current: Request?

    package init() {}

    package mutating func configure(size: CGSize, scale: CGFloat, tint: Tint) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
              scale > 0, let backing = Int(exactly: scale.rounded(.down)) else {
            configured = nil
            return
        }
        configured = Request(size: size, scale: max(1, backing), tint: tint)
    }

    package mutating func update(visible: Bool, frame: Int32? = nil) -> Bool {
        var next = configured
        if !visible {
            guard let current else { return false }
            next?.heldFrame = current.heldFrame ?? frame ?? 0
        }
        guard current != next else { return false }
        current = next
        return true
    }

    package mutating func reset() { current = nil }
}
