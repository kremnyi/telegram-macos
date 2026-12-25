#if !os(macOS)
import Foundation

public typealias SvgPictureReader = (_ file: Data, _ allows: (_ pixels: Int) -> Bool) -> SvgImage?

final class SvgRoom {
    private var left = 1 << 28

    func take(_ bytes: Int) -> Bool {
        guard bytes <= left else { return false }
        left -= bytes
        return true
    }

    func give(_ bytes: Int) { left += bytes }
}

final class SvgStore {
    static let pixelsPerWork = 16

    let room = SvgRoom(), mostWork: Int
    var reader: SvgPictureReader?
    var tiles: [SvgTile: SvgTexture] = [:], pictures: [Int: [SvgTexture]] = [:]
    private(set) var work = 0
    private var pixels = 1 << 24
    var isFull: Bool { work > mostWork }

    init(mostWork: Int) { self.mostWork = mostWork }

    func refuse() { work = mostWork + 1 }

    func allows(_ more: Int) -> Bool {
        if work <= mostWork { work += more }
        return work <= mostWork
    }

    func allows(pixels count: Int) -> Bool { allows(1 + count / Self.pixelsPerWork) }

    func allows(picture count: Int) -> Bool {
        guard count <= pixels, allows(pixels: count * 4) else { return false }
        pixels -= count
        return true
    }

    func take(_ bytes: Int) -> Bool {
        if room.take(bytes) { return true }
        tiles = [:]
        guard room.take(bytes) else {
            refuse()
            return false
        }
        return true
    }
}
#endif
