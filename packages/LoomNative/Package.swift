// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LoomNative",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "LoomNative", targets: ["LoomNative"])],
    dependencies: [
        .package(name: "ColorEquality", path: "../ColorEquality"),
        .package(name: "ColorPalette", path: "../ColorPalette"),
        .package(name: "Colors", path: "../Colors"),
        .package(name: "IdentifiedEquatable", path: "../IdentifiedEquatable"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "KeyboardKey", path: "../KeyboardKey"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "ObjcUtils", path: "../ObjcUtils"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit")
    ],
    targets: [
        .target(name: "LoomNative", dependencies: [
            "ColorEquality",
            "ColorPalette",
            "Colors",
            "IdentifiedEquatable",
            "ImageDecodeXPC",
            "KeyboardKey",
            "LoomAppKit",
            "ObjcUtils",
            "Strings",
            .product(name: "SwiftSignalKit", package: "SSignalKit")
        ])
    ]
)
