// swift-tools-version:5.9

import PackageDescription

let library = Context.environment["TELEGRAM_BRIDGE_LIBRARY"] ?? Context.packageDirectory + "/../target/release"

let package = Package(
    name: "TelegramBridge",
    products: [.library(name: "CTelegramBridge", targets: ["CTelegramBridge"])],
    targets: [
        .target(name: "CTelegramBridge", path: "include", publicHeadersPath: ".", linkerSettings: [
            .unsafeFlags(["-L" + library]),
            .unsafeFlags(["-Xlinker", "-rpath=" + library], .when(platforms: [.linux])),
            .linkedLibrary("telegram_bridge", .when(platforms: [.macOS, .linux, .android])),
            .linkedLibrary("telegram_bridge.dll", .when(platforms: [.windows])),
        ]),
    ]
)
