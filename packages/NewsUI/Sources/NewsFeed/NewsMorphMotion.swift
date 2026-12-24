import Foundation; import LoomCore
import PlatformServices

package enum NewsDisplayMode: Int {
    case compact
    case expanded

    package var other: NewsDisplayMode { self == .compact ? .expanded : .compact }

    package static var saved: NewsDisplayMode {
        return NewsDisplayMode(rawValue: UserDefaults.standard.integer(forKey: "NewsDisplayMode")) ?? .compact
    }

    package func save() {
        UserDefaults.standard.set(rawValue, forKey: "NewsDisplayMode")
    }
}

package enum NewsMorphMotion {
    package static let duration: Double = 0.5
    package static let modeDuration: Double = 0.25
    package static var reducesMotion: Bool { Platform.current.accessibility.reduceMotion }

    package static let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: duration), duration: duration, delay: 0)

    package static let panelDuration: Double = 0.35

    package static let panelCurve = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: panelDuration), duration: panelDuration, delay: 0)
}

package enum NewsPictureGeometry {
    package static func drawingSize(dimensions: CGSize, square: CGSize) -> CGSize? {
        guard dimensions.width > 0, dimensions.height > 0, square.width > 0, square.height > 0 else { return nil }
        let ratio = max(CGFloat(120) / 270, dimensions.width / dimensions.height)
        guard ratio <= 4 else { return nil }
        if ratio >= square.width / square.height {
            return CGSize(width: square.width + 2 * ceil(max(0, square.height * ratio - square.width) / 2), height: square.height)
        }
        return CGSize(width: square.width, height: square.height + 2 * ceil(max(0, square.width / ratio - square.height) / 2))
    }
}
