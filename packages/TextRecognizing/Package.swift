// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "TextRecognizing",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "TextRecognizing",
            targets: ["TextRecognizing"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LoomNativeShimmer", path: "../LoomNativeShimmer"),
        .package(name: "Translate", path: "../Translate"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "TextRecognizing",
            dependencies: [.product(name: "LoomCore", package: "Loom"),
                           .product(name: "LoomUI", package: "Loom"),
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "LoomNativeShimmer", package: "LoomNativeShimmer"),
                           .product(name: "Translate", package: "Translate", condition: nil),
                           .product(name: "DocumentXPC", package: "DocumentXPC")]),
        .testTarget(
            name: "TextRecognizingTests",
            dependencies: [
                "TextRecognizing",
                .product(name: "DocumentServer", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/TextRecognizingTests"),
    ]
)
