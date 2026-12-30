import Foundation
import TelegramRust

private func measure(_ operation: UInt64, _ input: [Double], _ count: Int) -> [Double] {
    var output = [Double](repeating: 0, count: count)
    let answer = telegram_canvas_strokes_measure(operation, input, input.count * 8, &output, count * 8)
    precondition(answer == TELEGRAM_RUST_DONE)
    return output
}

private func points(_ values: [Double]) -> [CGPoint] {
    stride(from: 0, to: values.count, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
}

private func point(_ values: [Double]) -> CGPoint { points(values)[0] }

private func pair(_ values: [Double]) -> (x: Double, y: Double) { (values[0], values[1]) }

public enum CanvasMetrics {
    public enum Brush: Sendable {
        case marker
        case pen
    }

    public static func strokeWidth(_ brush: Brush, normalized: Double, width: Double, height: Double) -> Double {
        measure(16, [brush == .marker ? 1 : 0, normalized, width, height], 1)[0]
    }

    public static func entityLineWidth(normalized: Double, width: Double, height: Double) -> Double {
        measure(17, [normalized, width, height], 1)[0]
    }

    public static func unit(width: Double, height: Double) -> Double { measure(19, [width, height], 1)[0] }
}

public struct CanvasTransform: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let radians: Double
    private let input: [Double]

    public init(width: Double, height: Double, angle: Double, flipped: Bool) {
        input = [width, height, angle, flipped ? 1 : 0]
        let out = measure(0, input, 3)
        (self.width, self.height, radians) = (out[0], out[1], out[2])
    }

    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        pair(Array(measure(0, input + [x, y], 5)[3...]))
    }
}

public enum CanvasVectorGeometry {
    public static func midPoint(start: (x: Double, y: Double), end: (x: Double, y: Double), mid: (x: Double, y: Double)) -> (x: Double, y: Double) {
        pair(measure(1, [start.x, start.y, end.x, end.y, mid.x, mid.y], 2))
    }

    public static func normalizedMid(start: (x: Double, y: Double), end: (x: Double, y: Double), midPoint: (x: Double, y: Double)) -> (x: Double, y: Double) {
        pair(measure(2, [start.x, start.y, end.x, end.y, midPoint.x, midPoint.y], 2))
    }

    public static func arrowHead(points: [(x: Double, y: Double)], lineWidth: Double, canvasWidth: Double, canvasHeight: Double) -> [(x: Double, y: Double)]? {
        guard points.count >= 3 else { return nil }
        let input = [lineWidth, canvasWidth, canvasHeight] + points.flatMap { [$0.x, $0.y] }
        var out = [Double](repeating: 0, count: 6)
        guard telegram_canvas_strokes_arrow_head(0, input, input.count * 8, &out, 48) == TELEGRAM_RUST_DONE else { return nil }
        return [(x: out[0], y: out[1]), (x: out[2], y: out[3]), (x: out[4], y: out[5])]
    }

    public static func markerBrushAlpha(alpha: Double, weight: Double) -> Double { measure(18, [alpha, weight], 1)[0] }

    public static func markerStamps(points: [(x: Double, y: Double)], weight: Double) -> [(x: Double, y: Double)] {
        guard !points.isEmpty else { return [] }
        let input = points.flatMap { [$0.x, $0.y] }
        var count = max(64, points.count * 12)
        while true {
            var out = [Double](repeating: 0, count: 1 + count * 2)
            guard telegram_canvas_strokes_marker_stamps(weight.bitPattern, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
            let found = Int(out[0].bitPattern)
            if found <= count { return (0 ..< found).map { (x: out[1 + $0 * 2], y: out[2 + $0 * 2]) } }
            count = found
        }
    }
}

public struct CanvasPlacement {
    private let values: [Double]

    public init(origin: CGPoint, viewScale: CGFloat, position: CGPoint, rotation: CGFloat, scale: CGFloat) {
        values = [origin.x, origin.y, viewScale, position.x, position.y, rotation, scale]
    }

    public func canvas(_ local: CGPoint) -> CGPoint { point(measure(20, values + [local.x, local.y], 2)) }

    public func edgeHandles(_ size: CGSize, inset: CGFloat) -> [CGPoint] { points(measure(3, values + [size.width, size.height, inset], 4)) }

    public func resizeHandles(_ size: CGSize) -> [(dx: Int, dy: Int, point: CGPoint)] {
        zip([(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)], points(measure(4, values + [size.width, size.height], 16))).map { ($0.0, $0.1, $1) }
    }

    public func tailHandle(_ size: CGSize, tail: CGPoint, mirrored: Bool) -> CGPoint {
        point(measure(5, values + [size.width, size.height, tail.x, tail.y, mirrored ? 1 : 0], 2))
    }

    public func outline(_ size: CGSize, inset: CGFloat) -> CGSize {
        let out = measure(6, values + [size.width, size.height, inset], 2)
        return CGSize(width: out[0], height: out[1])
    }
}

public enum CanvasManipulation {
    public static func minimumSide(_ image: CGSize) -> CGFloat { measure(11, [image.width, image.height], 1)[0] }

    public static func moved(_ position: CGPoint, by offset: CGPoint, in viewport: CanvasViewport) -> (position: CGPoint, snapsX: Bool, snapsY: Bool) {
        let out = measure(7, [position.x, position.y, offset.x, offset.y, viewport.imageSize.width, viewport.imageSize.height, viewport.size.width, viewport.scale], 4)
        return (CGPoint(x: out[0], y: out[1]), out[2] != 0, out[3] != 0)
    }

    public static func turned(scale: CGFloat, rotation: CGFloat, around center: CGPoint, from start: CGPoint, to end: CGPoint) -> (scale: CGFloat, rotation: CGFloat, snaps: Bool) {
        let out = measure(8, [scale, rotation, center.x, center.y, start.x, start.y, end.x, end.y], 3)
        return (out[0], out[1], out[2] != 0)
    }

    public static func resized(_ size: CGSize, dx: Int, dy: Int, by delta: CGPoint, scale: CGFloat, rotation: CGFloat, minimum: CGFloat, keepsAspect: Bool) -> (size: CGSize, shift: CGPoint) {
        let out = measure(9, [size.width, size.height, Double(dx), Double(dy), delta.x, delta.y, scale, rotation, minimum, keepsAspect ? 1 : 0], 4)
        return (CGSize(width: out[0], height: out[1]), CGPoint(x: out[2], y: out[3]))
    }

    public static func magnified(_ size: CGSize, by factor: CGFloat, minimum: CGFloat) -> CGSize {
        let out = measure(10, [size.width, size.height, factor, minimum], 2)
        return CGSize(width: out[0], height: out[1])
    }

    public static func tail(at local: CGPoint, of size: CGSize) -> CGPoint { point(measure(12, [local.x, local.y, size.width, size.height], 2)) }
}

public struct CanvasViewport {
    public var size: CGSize { didSet { update(13) } }
    public let imageSize: CGSize
    public private(set) var zoom: CGFloat = 1
    public private(set) var contentFrame = CGRect()
    public private(set) var scale: CGFloat = 1
    public private(set) var center = CGPoint()
    private var offset = CGPoint()

    public init(size: CGSize, imageSize: CGSize) {
        (self.size, self.imageSize) = (size, imageSize)
        update(13)
    }

    private var state: [Double] { [size.width, size.height, imageSize.width, imageSize.height, zoom, offset.x, offset.y] }

    private mutating func update(_ operation: UInt64, _ input: [Double] = []) {
        let out = measure(operation, state + input, 10)
        (zoom, offset, scale) = (out[0], CGPoint(x: out[1], y: out[2]), out[7])
        contentFrame = CGRect(x: out[3], y: out[4], width: out[5], height: out[6])
        center = CGPoint(x: out[8], y: out[9])
    }

    public func reference(_ location: CGPoint) -> CGPoint { point(measure(22, state + [location.x, location.y], 2)) }

    public func canvas(_ location: CGPoint) -> CGPoint { point(measure(21, state + [location.x, location.y], 2)) }

    public mutating func setZoom(_ value: CGFloat, anchor: CGPoint?) {
        let anchor = anchor ?? center
        update(14, [value, anchor.x, anchor.y])
    }

    public mutating func scroll(_ dx: CGFloat, _ dy: CGFloat) { update(15, [dx, dy]) }
}
