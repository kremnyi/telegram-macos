import Foundation

public struct UniqueGiftPixels: Equatable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bgra: [UInt8]

    public init(width: Int, height: Int, bytesPerRow: Int, bgra: [UInt8]) {
        (self.width, self.height, self.bytesPerRow, self.bgra) = (width, height, bytesPerRow, bgra)
    }
}

public enum UniqueGiftBackgroundRenderer {
    public typealias ColorConversion = (SIMD3<Double>) -> SIMD3<Double>

    public static let glyphPixelSize: Int = 96

    public static func alignedRow(_ width: Int) -> Int { (width * 4 + 63) & ~63 }
}
