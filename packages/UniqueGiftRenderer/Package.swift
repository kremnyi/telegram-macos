// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "UniqueGiftRenderer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftRenderer", targets: ["UniqueGiftRenderer"]),
        .library(name: "UniqueGiftRust", targets: ["UniqueGiftRust"]),
        .library(name: "GiftBackgroundTestSupport", targets: ["GiftBackgroundTestSupport"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramBridge", path: "../../rust/bridge"),
    ],
    targets: [
        .target(name: "UniqueGiftRenderer", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "UniqueGiftRust", dependencies: ["UniqueGiftRenderer", .product(name: "CTelegramBridge", package: "TelegramBridge")]),
        .target(name: "GiftBackgroundTestSupport", dependencies: ["UniqueGiftRenderer"]),
        .testTarget(name: "UniqueGiftRendererTests", dependencies: ["GiftBackgroundTestSupport", "UniqueGiftRenderer", "UniqueGiftRust"]),
    ]
)
