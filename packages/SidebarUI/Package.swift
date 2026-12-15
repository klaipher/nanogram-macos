// swift-tools-version:5.9

import Foundation
import PackageDescription

let coreLibraries: [(path: String, name: String)] = [
    ("webrtc/build/webrtc", "mac_framework_objc_static"),
    ("boringssl/build/boringssl/lib", "ssl"),
    ("boringssl/build/boringssl/lib", "crypto"),
    ("ffmpeg/build/ffmpeg/lib", "avformat"),
    ("ffmpeg/build/ffmpeg/lib", "avcodec"),
    ("ffmpeg/build/ffmpeg/lib", "swresample"),
    ("ffmpeg/build/ffmpeg/lib", "avutil"),
    ("OpenH264/build/output/lib", "openh264"),
    ("libvpx/build/libvpx/lib", "vpx"),
    ("dav1d/build/dav1d/lib", "dav1d"),
    ("libopus/build/libopus/lib", "opus"),
    ("Mozjpeg/build", "jpeg"),
    ("libwebp/build/libwebp/lib", "webpdemux"),
    ("libwebp/build/libwebp/lib", "webpdecoder"),
    ("libwebp/build/libwebp/lib", "webp"),
    ("libwebp/build/libwebp/lib", "sharpyuv"),
    ("tde2e/build/tde2e/lib", "tde2e"),
    ("tde2e/build/tde2e/lib", "tdutils"),
]
let coreXprojects = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects").standardized
let coreLinkerFlags: [String] = coreLibraries.flatMap { ["-L", coreXprojects.appendingPathComponent($0.path).path, "-l\($0.name)"] }

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let package = Package(
    name: "SidebarUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "SidebarUI", targets: ["SidebarUI"])],
    dependencies: [
        .package(name: "HiddenChatHooks", path: "../HiddenChatHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "ModalAlerts", path: "../ModalAlerts"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise")
    ],
    targets: [
        .target(name: "SidebarUI", dependencies: [
            .product(name: "HiddenChatHooks", package: "HiddenChatHooks"),
            .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
            .product(name: "ModalAlerts", package: "ModalAlerts"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "InlineStickers", package: "InlineStickers"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ], exclude: ["Loom"], swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "SidebarUITests", dependencies: ["SidebarUI", .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "rnoise", package: "rnoise")], linkerSettings: [.unsafeFlags(coreLinkerFlags)])
    ]
)
