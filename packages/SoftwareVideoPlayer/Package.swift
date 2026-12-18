// swift-tools-version:5.9

import PackageDescription
import Foundation

// The tests link TelegramMediaPlayer's FFmpeg binding directly, so the FFmpeg static libraries must be on the link line.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let libraryDirectories = ["FFmpeg/build/ffmpeg/lib", "libvpx/build/libvpx/lib", "libopus/build/libopus/lib", "dav1d/build/dav1d/lib"]
let libraryNames = ["avformat", "avcodec", "avutil", "swresample", "vpx", "opus", "dav1d", "z", "bz2", "iconv"]
var testLinkerSettings: [LinkerSetting] = [LinkerSetting.unsafeFlags(libraryDirectories.map { "-L" + root.appendingPathComponent("core-xprojects/" + $0).path })]
testLinkerSettings += libraryNames.map { LinkerSetting.linkedLibrary($0) }

let package = Package(
    name: "SoftwareVideoPlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SoftwareVideoPlayer", targets: ["SoftwareVideoPlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    ],
    targets: [
        .target(
            name: "SoftwareVideoPlayer",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            ],
            path: "Sources/SoftwareVideoPlayer"),
        .testTarget(
            name: "SoftwareVideoPlayerTests",
            dependencies: [
                "SoftwareVideoPlayer",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
            ],
            path: "Tests/SoftwareVideoPlayerTests",
            linkerSettings: testLinkerSettings),
    ]
)
