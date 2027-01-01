import Foundation
import TelegramRust

public struct DesktopMapCamera: Equatable {
    static let tileSide = 256.0

    public private(set) var x: Double
    public private(set) var y: Double
    public private(set) var zoom: Double

    public init(x: Double = 0.5, y: Double = 0.5, zoom: Double = 0) {
        (self.x, self.y, self.zoom) = (x, y, zoom)
    }

    public init(_ center: PlatformCoordinate, span: Double, in size: CGSize) {
        self = Self().camera(0, size, center.latitude, center.longitude, span)
    }

    public var center: PlatformCoordinate? { place(ask(1)) }
    var side: Double { Self.tileSide * exp2(zoom) }

    static func nearest(_ distance: Double) -> Double { distance - distance.rounded() }

    private func ask(_ question: UInt64, _ size: CGSize = CGSize(), _ a: Double = 0, _ b: Double = 0, _ c: Double = 0, _ d: Double = 0, count: Int = 3) -> [Double] {
        let input = [x, y, zoom, Double(size.width), Double(size.height), a, b, c, d]
        var output = [Double](repeating: .nan, count: count)
        _ = telegram_map_camera(question, input, input.count * 8, &output, count * 8)
        return output
    }

    private func camera(_ question: UInt64, _ size: CGSize = CGSize(), _ a: Double = 0, _ b: Double = 0, _ c: Double = 0, _ d: Double = 0) -> DesktopMapCamera {
        let answer = ask(question, size, a, b, c, d)
        return DesktopMapCamera(x: answer[0], y: answer[1], zoom: answer[2])
    }

    private func place(_ answer: [Double]) -> PlatformCoordinate? { PlatformCoordinate(latitude: answer[0], longitude: answer[1]) }

    public func coordinate(at point: CGPoint, in size: CGSize) -> PlatformCoordinate? { place(ask(2, size, Double(point.x), Double(point.y))) }

    public func point(of coordinate: PlatformCoordinate, in size: CGSize) -> CGPoint {
        let answer = ask(3, size, coordinate.latitude, coordinate.longitude)
        return CGPoint(x: answer[0], y: answer[1])
    }

    public func moved(by offset: CGPoint, in size: CGSize) -> DesktopMapCamera { camera(4, size, Double(offset.x), Double(offset.y)) }

    public func zoomed(by change: Double, around point: CGPoint, in size: CGSize) -> DesktopMapCamera { camera(5, size, Double(point.x), Double(point.y), change) }

    public func kept(in size: CGSize) -> DesktopMapCamera { camera(6, size) }

    func between(_ target: DesktopMapCamera, _ progress: Double) -> DesktopMapCamera { camera(7, CGSize(), target.x, target.y, target.zoom, progress) }

    func tiles(in size: CGSize) -> [(tile: DesktopMapTile, frame: CGRect)] {
        var answer = ask(8, size, count: 3 + 64 * 4)
        if answer[0] > 64 { answer = ask(8, size, count: 3 + Int(answer[0]) * 4) }
        let side = CGSize(width: answer[2], height: answer[2])
        return stride(from: 3, to: 3 + Int(answer[0]) * 4, by: 4).map { at in
            let tile = DesktopMapTile(zoom: Int(answer[1]), x: Int(answer[at]), y: Int(answer[at + 1]))
            return (tile, CGRect(origin: CGPoint(x: answer[at + 2], y: answer[at + 3]), size: side))
        }
    }
}
