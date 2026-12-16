// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "VideoPreload",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "VideoPreload", targets: ["VideoPreload"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "ChunkMediaPlayer", path: "../ChunkMediaPlayer"),
    ],
    targets: [
        .target(
            name: "VideoPreload",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HLSPlayback", package: "HLSPlayback"),
                .product(name: "ChunkMediaPlayer", package: "ChunkMediaPlayer"),
            ],
            path: "Sources/VideoPreload"),
    ]
)
