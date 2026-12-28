import Foundation

public struct PlatformTextMask {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    public init(x: Int, y: Int, width: Int, height: Int, bytes: [UInt8]) {
        (self.x, self.y, self.width, self.height, self.bytes) = (x, y, width, height, bytes)
    }
}

public protocol PlatformFormulaText: AnyObject {
    func width(of text: String, size: CGFloat) -> CGFloat
    func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat) -> PlatformTextMask?
}

public extension Platform {
    private static let formulaTextLock = NSLock()
    private static var installedFormulaText: PlatformFormulaText?

    static var formulaText: PlatformFormulaText? {
        get { formulaTextLock.withLock { installedFormulaText } }
        set { formulaTextLock.withLock { installedFormulaText = newValue } }
    }
}

struct FormulaTextPiece: Equatable {
    var text: String
    let isForeign: Bool
}

extension OpenTypeFormulaFont {
    private static let longestPiece = 512, finestPixels: CGFloat = 160

    func pieces(of text: String) -> [FormulaTextPiece] {
        var pieces: [FormulaTextPiece] = [], between = ""
        func add(_ text: String, isForeign: Bool) {
            guard !text.isEmpty else { return }
            if pieces.last?.isForeign == isForeign { pieces[pieces.count - 1].text += text } else { pieces.append(FormulaTextPiece(text: text, isForeign: isForeign)) }
        }
        for character in text {
            let isForeign = !character.isASCII && character.unicodeScalars.contains { glyphIndex(for: $0) == 0 }
            let follows = pieces.last.map { $0.isForeign && $0.text.utf8.count < Self.longestPiece } ?? false
            if isForeign {
                add(between, isForeign: follows)
                add(String(character), isForeign: true)
                between = ""
            } else if follows, !character.isLetter {
                between.append(character)
            } else {
                add(between + String(character), isForeign: false)
                between = ""
            }
        }
        add(between, isForeign: false)
        return pieces
    }

    func metrics(of pieces: [FormulaTextPiece], size: CGFloat, with letters: PlatformFormulaText) -> PlatformGlyphMetrics {
        var advance: CGFloat = 0, low = SIMD2(Double.infinity, .infinity), high = SIMD2(-Double.infinity, -.infinity)
        for piece in pieces {
            let part = piece.isForeign ? metrics(ofForeign: piece.text, size: size, with: letters) : ownMetrics(of: piece.text, size: size)
            let start = SIMD2(Double(advance + part.bounds.origin.x), Double(part.bounds.origin.y)), size = SIMD2(Double(part.bounds.size.width), Double(part.bounds.size.height))
            if size.min() > 0 { (low, high) = (pointwiseMin(low, start), pointwiseMax(high, start + size)) }
            advance += part.advance
        }
        let size = high - low
        return PlatformGlyphMetrics(advance: advance, bounds: size.min() > 0 ? NSMakeRect(CGFloat(low.x), CGFloat(low.y), CGFloat(size.x), CGFloat(size.y)) : CGRect())
    }

    private func metrics(ofForeign text: String, size: CGFloat, with letters: PlatformFormulaText) -> PlatformGlyphMetrics {
        let scale = min(8, max(0.5, Self.finestPixels / size)), width = letters.width(of: text, size: size)
        guard let mask = letters.mask(of: text, size: size, scale: scale, x: 0) else { return PlatformGlyphMetrics(advance: width, bounds: CGRect()) }
        return PlatformGlyphMetrics(advance: width, bounds: NSMakeRect(CGFloat(mask.x) / scale, -CGFloat(mask.y + mask.height) / scale, CGFloat(mask.width) / scale, CGFloat(mask.height) / scale))
    }
}
