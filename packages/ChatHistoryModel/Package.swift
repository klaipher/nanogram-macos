// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ChatHistoryModel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHistoryModel", targets: ["ChatHistoryModel"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LoomNativeShimmer", path: "../LoomNativeShimmer"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "MessageUtils", path: "../MessageUtils"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "MediaFetchPolicy", path: "../MediaFetchPolicy"),
        .package(name: "MediaSenderTypes", path: "../MediaSenderTypes"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "Translate", path: "../Translate"),
        .package(name: "IdentifiedEquatable", path: "../IdentifiedEquatable"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
    ],
    targets: [
        .target(
            name: "ChatHistoryModel",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomNativeShimmer", package: "LoomNativeShimmer"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "InlineStickers", package: "InlineStickers"),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "MessageUtils", package: "MessageUtils", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy", condition: nil),
                .product(name: "MediaSenderTypes", package: "MediaSenderTypes", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "Translate", package: "Translate"),
            ],
            path: "Sources/ChatHistoryModel"),
        .testTarget(
            name: "ChatHistoryModelTests",
            dependencies: [
                "ChatHistoryModel",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "IdentifiedEquatable", package: "IdentifiedEquatable"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
