// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let package: Package
if portableOnly && !hasEngine {
package = Package(
    name: "GroupCallScreenUI",
    dependencies: [.package(name: "PlatformServices", path: "../PlatformServices")],
    targets: [
        .target(
            name: "GroupCallScreenUI",
            dependencies: ["PlatformServices"],
            path: "Sources/GroupCallScreenUI/Portable"),
        .testTarget(
            name: "GroupCallScreenUITests",
            dependencies: ["GroupCallScreenUI", "PlatformServices"],
            path: "Tests/GroupCallScreenUITests/Portable"),
    ]
)
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("HotKey", "../HotKey"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
]
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls")]
let macProducts: [Target.Dependency] = portableOnly ? [] : [.product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: .when(platforms: [.macOS]))]
let macTestProducts: [Target.Dependency] = portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit")]
let linksCalls = !portableOnly || Context.environment["CLIENT_CALLS_LIBRARY"]?.isEmpty == false
let macTests = portableOnly ? ["GroupVideoCoverageMacTests.swift", "PushToTalk/PushToTalkReleaseMacTests.swift"] : []
let tests: Target = .testTarget(
    name: "GroupCallScreenUITests",
    dependencies: [
        "GroupCallScreenUI",
        .product(name: "InputDataUI", package: "InputDataUI"),
        .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramContext", package: "TelegramContext"),
        .product(name: "TelegramTheme", package: "TelegramTheme"),
        .product(name: "TelegramCallsCore", package: "TelegramCallsCore"),
        .product(name: "LottiePlayer", package: "LottiePlayer"),
        .product(name: "TelegramUtils", package: "TelegramUtils"),
        .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        .product(name: "FeatureNavigation", package: "FeatureNavigation"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomCompiler", package: "Loom"),
        .product(name: "LoomTelegram", package: "LoomTelegram"),
        .product(name: "LoomUI", package: "Loom"),
    ] + macTestProducts,
    exclude: macTests)

package = Package(
    name: "GroupCallScreenUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GroupCallScreenUI", targets: ["GroupCallScreenUI"]),
    ],
    dependencies: [
        .package(path: "../ChatModeTypes"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "InputView", path: "../InputView"), .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + macPackages + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GroupCallScreenUI",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + macProducts + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GroupCallScreenUI",
            exclude: ["Loom"],
            swiftSettings: portableOnly ? [] : [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ] + (linksCalls ? [tests] : [])
)
}
