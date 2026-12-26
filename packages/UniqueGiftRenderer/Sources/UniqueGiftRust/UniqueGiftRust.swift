import CTelegramBridge
import Foundation
import UniqueGiftRenderer

extension UniqueGiftBackgroundRenderer {
    public static func render(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyph: UniqueGiftGlyphMask?, scale: CGFloat, placeholder: Bool = false, convert: ColorConversion = { $0 }) -> UniqueGiftPixels? {
        let across = (geometry.size.width * scale).rounded(.up), down = (geometry.size.height * scale).rounded(.up)
        guard across > 0, down > 0, across <= TELEGRAM_GIFT_MAX_SIDE, down <= TELEGRAM_GIFT_MAX_SIDE, across * down <= TELEGRAM_GIFT_MAX_PIXELS else { return nil }
        let width = Int(across), height = Int(down), bytesPerRow = alignedRow(width)
        let numbers = list(UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: glyph != nil, placeholder: placeholder), scale: scale, convert: convert)
        let alpha = glyph?.alpha ?? []
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard telegram_gift_background(numbers, numbers.count, alpha, alpha.count, UInt32(glyph?.width ?? 0), UInt32(glyph?.height ?? 0), &bgra, bgra.count) == TELEGRAM_BRIDGE_DONE else { return nil }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }

    private static func components(_ rgb: UInt32) -> SIMD3<Double> {
        SIMD3(Double((rgb >> 16) & 0xff), Double((rgb >> 8) & 0xff), Double(rgb & 0xff)) / 255
    }

    private static func list(_ layers: UniqueGiftBackgroundLayers, scale: CGFloat, convert: ColorConversion) -> [Double] {
        let gradient = layers.gradients.first { $0.glyphMask == nil }, pattern = layers.gradients.first { $0.glyphMask != nil }
        var list: [Double] = []
        list.reserveCapacity(82 + 4 * (pattern?.glyphMask?.count ?? 0))
        list.add(layers.bounds.size.width, layers.bounds.size.height, scale, layers.cornerRadius)
        list.add(layers.fill == nil ? 0 : 1, gradient == nil ? 0 : 1, pattern == nil ? 0 : 1)
        if let fill = layers.fill { list.add(convert(components(fill))) }
        if let gradient, let first = gradient.stops.first, let last = gradient.stops.last {
            let from = components(first.rgb), to = components(last.rgb)
            list.add(gradient)
            for step in 0 ... 16 { list.add(convert(from + (to - from) * (Double(step) / 16))) }
        }
        if let pattern, let stop = pattern.stops.first, let items = pattern.glyphMask, let item = items.first {
            list.add(pattern)
            list.add(convert(components(stop.rgb)))
            list.add(stop.alpha, item.alpha)
            for item in items { list.add(item.frame) }
        }
        return list
    }
}

private extension Array where Element == Double {
    mutating func add(_ values: CGFloat...) { for value in values { append(Double(value)) } }
    mutating func add(_ color: SIMD3<Double>) { append(color.x); append(color.y); append(color.z) }
    mutating func add(_ rect: CGRect) { add(rect.origin.x, rect.origin.y, rect.size.width, rect.size.height) }
    mutating func add(_ layer: UniqueGiftGradientLayer) {
        add(layer.ellipse.center.x, layer.ellipse.center.y, layer.ellipse.radii.width, layer.ellipse.radii.height)
        add(layer.clip)
    }
}
