// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "EmojiCatalog",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "EmojiCatalog", targets: ["EmojiCatalog"])],
    dependencies: [
        .package(path: "../Loom"), .package(path: "../TelegramMediaImages"),
    ],
    targets: [
        .target(name: "EmojiCatalog", dependencies: [
            "TelegramMediaImages", .product(name: "LoomApp", package: "Loom"),
        ]),
        .testTarget(name: "EmojiCatalogTests", dependencies: ["EmojiCatalog", .product(name: "LoomApp", package: "Loom")]),
    ]
)
