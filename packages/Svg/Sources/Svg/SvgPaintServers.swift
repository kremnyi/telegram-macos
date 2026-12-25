#if !os(macOS)
import Foundation

struct SvgTile: Hashable {
    let owner: Int, width: Int, height: Int
    let numbers: [Float]
}

extension SvgPainter {
    private static let mostLayer = 6_291_456.0, mostTile = 4_194_304.0, mostSide = 8192.0, mostBlur = 532.0

    private func units(_ value: SvgText?, isBoxByDefault: Bool, _ spot: Spot, _ box: SvgRect) -> SvgFrameOfUnits {
        SvgFrameOfUnits(isBox: value?.isWord(isBoxByDefault ? "userspaceonuse" : "objectboundingbox") == true ? !isBoxByDefault : isBoxByDefault, box: box, view: SvgPoint(Double(spot.view.x), Double(spot.view.y)), fontSize: spot.look.fontSize)
    }

    func box(_ spot: Spot) -> SvgRect? {
        var local = spot
        local.matrix = .identity
        return bounds(local)?.rect
    }

    private func region(of element: Int, units name: String, _ spot: Spot) -> SvgRect? {
        let element = tree.elements[element], isBox = element[name]?.isWord("userspaceonuse") != true, box = isBox ? box(spot) : SvgRect(low: .zero, high: .zero)
        guard let box, canvas.allows(element.cost) else { return nil }
        let units = units(element[name], isBoxByDefault: true, spot, box), size = isBox ? box.size : units.view, low = box.low - size * 0.1
        let result = units.rect(or: SvgRect(low: low, high: low + size * 1.2)) { element[$0] }
        return result.isEmpty ? nil : result
    }

    func region(of mask: Int, _ spot: Spot) -> [SvgPoint]? { region(of: mask, units: "maskUnits", spot)?.corners.map(spot.matrix.moved) }

    func filtered(_ spot: Spot, _ draw: (SvgPainter, Spot) -> Void) -> Bool {
        guard let text = spot.look.own.filter, canvas.allows(text.count / 4), let parts = SvgFilterPart.read(text, tree) else { return false }
        switch layer(parts, spot) {
        case .plain: return false
        case .empty: return true
        case let .drawn(layer):
            draw(SvgPainter(tree, layer.canvas), layer.spot)
            paint(layer, spot)
            return true
        }
    }

    private func paint(_ layer: SvgFilterLayer, _ spot: Spot) {
        let result = layer.steps.reduce(layer.canvas.film(at: layer.box)) { film, steps in film.flatMap { SvgEffect.develop(steps, $0, canvas.store) } }
        guard let film = result, let texture = film.texture() else { return }
        var place = AffineTransform(SvgPoint(1, 1), SvgPoint(Double(film.box.columns.lowerBound), Double(film.box.rows.lowerBound)))
        place.append(layer.toDevice)
        let corners = SvgRect(low: .zero, high: SvgPoint(Double(texture.width), Double(texture.height))).corners.map(place.moved)
        if let ink = SvgTextureInk(texture, place, opacity: spot.opacity) { canvas.paint([corners], isEvenOdd: false, .texture(ink), inside: spot.mask) }
    }

    private func layer(_ parts: [SvgFilterPart], _ spot: Spot) -> SvgFiltered {
        let matrix = spot.matrix, isPlain = matrix.m12 == 0 && matrix.m21 == 0
        var scale = isPlain ? SvgPoint(Double(matrix.m11), Double(matrix.m22)) : SvgPoint(length(matrix.m11, matrix.m12), length(matrix.m21, matrix.m22)), origin = isPlain ? SvgPoint(Double(matrix.tX), Double(matrix.tY)) : .zero, mostBlur = Self.mostBlur
        for _ in 0 ..< 8 {
            guard scale.x != 0, scale.y != 0, let toUser = AffineTransform(scale, origin).svgInverse else { return .empty }
            var toDevice = toUser
            toDevice.append(matrix)
            guard let back = toDevice.svgInverse else { return .empty }
            let view = SvgRect(around: canvas.corners.map(back.moved)), visible = SvgBox(from: view.low, to: view.high)
            guard let draft = recipes(parts, spot, scale, origin, SvgBox(from: SvgPoint(repeating: -.greatestFiniteMagnitude), to: SvgPoint(repeating: .greatestFiniteMagnitude)), mostBlur) else { return .plain }
            guard let regions = draft.regions else { return .empty }
            let reach = draft.steps.joined().reduce(0 as Double?) { known, step in known.flatMap { known in step.reach.map { known + $0 } } }
            let room = reach.map { visible.grown(Int(min(1e8, $0))) } ?? regions.reduce(visible) { $0.union($1 ?? $0) }, box = regions[0]?.clamped(to: room) ?? room
            guard box.count > 0 else { return .empty }
            let fit = min(1, (Self.mostLayer / Double(box.count)).squareRoot(), Self.mostSide / Double(box.columns.count), Self.mostSide / Double(box.rows.count))
            if fit < 1 {
                (scale, origin, mostBlur) = (scale * fit * 0.95, origin * fit * 0.95, mostBlur * fit * 0.95)
                continue
            }
            guard let steps = recipes(parts, spot, scale, origin, room, mostBlur)?.steps, let sheet = SvgCanvas(width: box.columns.count, height: box.rows.count, store: canvas.store) else { return .empty }
            var inner = spot
            (inner.opacity, inner.mask, inner.isMasked) = (1, nil, false)
            inner.matrix = AffineTransform(scale, origin - SvgPoint(Double(box.columns.lowerBound), Double(box.rows.lowerBound)))
            return .drawn(SvgFilterLayer(sheet, box, inner, steps, toDevice))
        }
        return .plain
    }

    private func recipes(_ parts: [SvgFilterPart], _ spot: Spot, _ scale: SvgPoint, _ origin: SvgPoint, _ room: SvgBox, _ mostBlur: Double) -> (steps: [[SvgEffect]], regions: [SvgBox?]?)? {
        var steps: [[SvgEffect]] = [], regions: [SvgBox?] = []
        for part in parts {
            switch part {
            case let .function(name, values):
                var recipe = SvgRecipe(units(nil, isBoxByDefault: false, spot, SvgRect(low: .zero, high: .zero)), nil, scale: scale, origin: origin, room: room, mostBlur: mostBlur)
                guard recipe.add(name, values) else { return nil }
                steps.append(recipe.steps)
                regions.append(nil)
            case let .filter(filter):
                let element = tree.elements[filter]
                guard let region = region(of: filter, units: "filterUnits", spot) else { return ([], nil) }
                let isBox = element["primitiveUnits"]?.isWord("objectboundingbox") == true
                guard let box = isBox ? box(spot) : SvgRect(low: .zero, high: .zero), canvas.allows(element.children.count) else { return ([], nil) }
                var recipe = SvgRecipe(units(element["primitiveUnits"], isBoxByDefault: false, spot, box), region, scale: scale, origin: origin, room: room, mostBlur: mostBlur), base = inherited(filter)
                base.read(tree.declarations(of: filter, canvas.allows(_:)) ?? [], view: .zero)
                for child in element.children {
                    guard canvas.allows(64), let declarations = tree.declarations(of: child, canvas.allows(_:)) else { return ([], nil) }
                    let parts = tree.elements[child].children.map { tree.elements[$0] }
                    guard canvas.allows(parts.reduce(tree.elements[child].cost * 8) { $0 + $1.cost * 8 }) else { return ([], nil) }
                    var look = base
                    look.read(declarations, view: .zero)
                    guard recipe.add(tree.elements[child], parts, look) else { return nil }
                }
                steps.append(recipe.steps)
                regions.append(recipe.region)
            }
        }
        return (steps, regions)
    }

    func pattern(_ target: Int, _ spot: Spot, _ paths: [SvgPath], opacity: Float) -> SvgShade? {
        guard let tile = tile(target, spot, paths), let texture = canvas.store.tiles[tile.key] ?? draw(tile, spot.path) else { return nil }
        return SvgTextureInk(texture, tile.matrix, opacity: opacity, repeats: true).map(SvgShade.texture)
    }

    private func tile(_ target: Int, _ spot: Spot, _ paths: [SvgPath]) -> SvgPlacedTile? {
        var chain = [target]
        while chain.count < Self.depth, let next = tree.element(tree.elements[chain[chain.count - 1]].link, named: "pattern"), !chain.contains(next) { chain.append(next) }
        guard canvas.allows(chain.reduce(0) { $0 + tree.elements[$1].cost * 4 + tree.elements[$1].children.count }) else { return nil }
        func value(_ name: String) -> SvgText? { chain.lazy.compactMap { tree.elements[$0][name] }.first }
        guard let owner = chain.first(where: { tree.elements[$0].children.contains { tree.elements[$0].isDrawn } }), !spot.path.contains(owner) else { return nil }
        let box = SvgBounds(paths: paths).rect, units = units(value("patternUnits"), isBoxByDefault: true, spot, box)
        let tile = units.rect(or: SvgRect(low: units.isBox ? box.low : .zero, high: units.isBox ? box.low : .zero), value)
        var matrix = value("patternTransform").map { AffineTransform(SvgMatrix($0)) } ?? .identity
        matrix.append(spot.matrix)
        let size = tile.size * SvgPoint(length(matrix.m11, matrix.m12), length(matrix.m21, matrix.m22))
        guard !tile.isEmpty, size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return nil }
        let fit = min(1, (Self.mostTile / size.x / size.y).squareRoot(), Self.mostSide / size.x, Self.mostSide / size.y), width = Int(max(1, (size.x * fit - 0.001).rounded(.up))), height = Int(max(1, (size.y * fit - 0.001).rounded(.up)))
        let step = SvgPoint(tile.size.x / Double(width), tile.size.y / Double(height)), frame = SvgFrame(value("viewBox")), isBox = value("patternContentUnits")?.isWord("objectboundingbox") == true
        var content = AffineTransform(isBox && frame == nil ? box.size : SvgPoint(1, 1), .zero), view = spot.view
        if let frame {
            content = AffineTransform(frame.matrix(into: SIMD2(Float(tile.size.x), Float(tile.size.y)), value("preserveAspectRatio")))
            view = frame.size
        }
        content.append(AffineTransform(1 / step, .zero))
        let key = SvgTile(owner: owner, width: width, height: height, numbers: [content.m11, content.m22, content.tX, content.tY].map { Float($0) } + [view.x, view.y])
        matrix.prepend(AffineTransform(step, tile.low))
        return SvgPlacedTile(key, content, view, matrix)
    }

    private func draw(_ tile: SvgPlacedTile, _ path: [Int]) -> SvgTexture? {
        guard let sheet = SvgCanvas(width: tile.key.width, height: tile.key.height, store: canvas.store) else { return nil }
        let painter = SvgPainter(tree, sheet)
        guard let spot = painter.enter(tile.key.owner, Spot(look: inherited(tile.key.owner), matrix: tile.content, view: tile.view, path: path)) else { return nil }
        for child in children(spot) { painter.paint(child, spot) }
        canvas.store.tiles[tile.key] = sheet.texture()
        return canvas.store.tiles[tile.key]
    }
}

private final class SvgPlacedTile {
    let key: SvgTile, content: AffineTransform, view: SIMD2<Float>, matrix: AffineTransform

    init(_ key: SvgTile, _ content: AffineTransform, _ view: SIMD2<Float>, _ matrix: AffineTransform) { (self.key, self.content, self.view, self.matrix) = (key, content, view, matrix) }
}

private final class SvgFilterLayer {
    let canvas: SvgCanvas, box: SvgBox, spot: SvgPainter.Spot, steps: [[SvgEffect]], toDevice: AffineTransform

    init(_ canvas: SvgCanvas, _ box: SvgBox, _ spot: SvgPainter.Spot, _ steps: [[SvgEffect]], _ toDevice: AffineTransform) { (self.canvas, self.box, self.spot, self.steps, self.toDevice) = (canvas, box, spot, steps, toDevice) }
}

private enum SvgFiltered {
    case plain, empty, drawn(SvgFilterLayer)
}

extension SvgPainter {
    private func levels(_ index: Int) -> [SvgTexture] {
        if let known = canvas.store.pictures[index] { return known }
        canvas.store.pictures[index] = []
        let element = tree.elements[index]
        guard let link = element["href"] ?? element["xlink:href"], canvas.allows(link.count / 4), let file = link.dataFile, let image = canvas.store.reader?(file, canvas.store.allows(picture:)), let texture = SvgTexture(image, store: canvas.store) else { return [] }
        canvas.store.pictures[index] = [texture]
        return [texture]
    }

    func pictureRect(_ spot: Spot) -> SvgRect? {
        let index = spot.path[spot.path.count - 1], element = tree.elements[index], units = units(nil, isBoxByDefault: false, spot, SvgRect(low: .zero, high: .zero))
        guard canvas.allows(element.cost) else { return nil }
        var size = SvgPoint(units.length(element["width"], isHigh: false) ?? 0, units.length(element["height"], isHigh: true) ?? 0)
        let isWide = units.length(element["width"], isHigh: false) == nil, isHigh = units.length(element["height"], isHigh: true) == nil
        if isWide || isHigh, let picture = levels(index).first {
            let own = SvgPoint(Double(picture.width), Double(picture.height))
            if isWide { size.x = isHigh ? own.x : size.y * own.x / own.y }
            if isHigh { size.y = isWide ? own.y : size.x * own.y / own.x }
        }
        let low = SvgPoint(units.length(element["x"], isHigh: false) ?? 0, units.length(element["y"], isHigh: true) ?? 0), rect = SvgRect(low: low, high: low + size)
        return rect.isEmpty ? nil : rect
    }

    func paintPicture(_ spot: Spot) {
        let index = spot.path[spot.path.count - 1]
        guard let rect = pictureRect(spot), let picture = levels(index).first else { return }
        let own = SvgPoint(Double(picture.width), Double(picture.height)), room = SIMD2(Float(rect.size.x), Float(rect.size.y))
        var place = AffineTransform(SvgFrame(size: SIMD2(Float(own.x), Float(own.y))).matrix(into: room, tree.elements[index]["preserveAspectRatio"]))
        place.append(AffineTransform(SvgPoint(1, 1), rect.low))
        let ends = [SvgPoint.zero, own].map(place.moved), low = SvgPoint(max(rect.low.x, ends[0].x), max(rect.low.y, ends[0].y)), high = SvgPoint(min(rect.high.x, ends[1].x), min(rect.high.y, ends[1].y))
        place.append(spot.matrix)
        var level = 0, shrink = min(length(place.m11, place.m12), length(place.m21, place.m22))
        while shrink > 0, shrink <= 0.5, spot.look.isSmooth, let last = canvas.store.pictures[index]?.last, last.width > 1 || last.height > 1 {
            (level, shrink) = (level + 1, shrink * 2)
            if let known = canvas.store.pictures[index], known.count <= level {
                guard let next = last.half(canvas.store) else { return }
                canvas.store.pictures[index]?.append(next)
            }
        }
        guard let texture = canvas.store.pictures[index]?[level] else { return }
        place.prepend(AffineTransform(own / SvgPoint(Double(texture.width), Double(texture.height)), .zero))
        guard let ink = SvgTextureInk(texture, place, opacity: spot.opacity, isSmooth: spot.look.isSmooth) else { return }
        canvas.paint([SvgRect(low: low, high: high).corners.map(spot.matrix.moved)], isEvenOdd: false, .texture(ink), inside: spot.mask)
    }
}

enum SvgFilterPart {
    case function(String, SvgText), filter(Int)

    static func read(_ text: SvgText, _ tree: SvgTree) -> [SvgFilterPart]? {
        var parts: [SvgFilterPart] = [], rest = text.trimmed
        while !rest.isEmpty {
            guard parts.count < 64, let open = rest.firstIndex(of: UInt8(ascii: "(")) else { return nil }
            var depth = 0
            guard let end = rest[open...].firstIndex(where: { byte in
                if byte == UInt8(ascii: "(") { depth += 1 }
                if byte == UInt8(ascii: ")") { depth -= 1 }
                return depth == 0
            }) else { return nil }
            let name = String(decoding: rest[..<open].prefix(16), as: UTF8.self).lowercased()
            if name == "url" {
                if let filter = tree.element(rest[...end].reference, named: "filter") { parts.append(.filter(filter)) }
            } else {
                parts.append(.function(name, rest[(open + 1) ..< end].trimmed))
            }
            rest = rest[(end + 1)...].trimmed
        }
        return parts.isEmpty ? nil : parts
    }
}

private func length(_ x: CGFloat, _ y: CGFloat) -> Double { (Double(x) * Double(x) + Double(y) * Double(y)).squareRoot() }

private extension AffineTransform {
    init(_ scale: SvgPoint, _ origin: SvgPoint) { self.init(m11: CGFloat(scale.x), m12: 0, m21: 0, m22: CGFloat(scale.y), tX: CGFloat(origin.x), tY: CGFloat(origin.y)) }
}

private extension ArraySlice where Element == UInt8 {
    var dataFile: Data? {
        guard starts(Array("data:".utf8), at: startIndex, ignoresCase: true), let comma = firstIndex(of: UInt8(ascii: ",")) else { return nil }
        let head = String(decoding: self[startIndex ..< comma].suffix(16), as: UTF8.self).lowercased()
        var body: [UInt8] = [], index = comma + 1
        while index < endIndex {
            if self[index] == UInt8(ascii: "%"), index + 2 < endIndex, let byte = UInt8(String(decoding: self[(index + 1) ... (index + 2)], as: UTF8.self), radix: 16) {
                body.append(byte)
                index += 3
            } else {
                body.append(self[index])
                index += 1
            }
        }
        guard head.hasSuffix(";base64") else { return Data(body) }
        body.removeAll { svgIsSpace($0) || $0 == UInt8(ascii: "=") }
        body.append(contentsOf: repeatElement(UInt8(ascii: "="), count: (4 - body.count % 4) % 4))
        return Data(base64Encoded: Data(body))
    }
}
#endif
