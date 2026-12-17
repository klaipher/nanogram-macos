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
    name: "LottiePlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LottiePlayer", targets: ["LottiePlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "VP9Hardware", path: "../VP9Hardware"),
        .package(name: "NanogramRuntime", path: "../NanogramRuntime"),
    ],
    targets: [
        .target(
            name: "LottiePlayer",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "VP9Hardware", package: "VP9Hardware"),
                .product(name: "NanogramRuntime", package: "NanogramRuntime"),
            ],
            path: "Sources/LottiePlayer"),
        .testTarget(name: "LottiePlayerTests", dependencies: ["LottiePlayer", .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil)], path: "Tests/LottiePlayerTests", linkerSettings: testLinkerSettings),
    ]
)
