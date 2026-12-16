// swift-tools-version:5.5

import PackageDescription

let testLibraries: [(path: String, name: String)] = [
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
    ("libwebp/build/libwebp/lib", "webp"),
    ("libwebp/build/libwebp/lib", "webpdemux"),
    ("libwebp/build/libwebp/lib", "sharpyuv"),
    ("tde2e/build/tde2e/lib", "tde2e"),
    ("tde2e/build/tde2e/lib", "tdutils"),
]
let testLinkerFlags: [String] = testLibraries.flatMap { ["-L", "../../core-xprojects/" + $0.path, "-l" + $0.name] }

let package = Package(
    name: "TelegramMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "TelegramMedia",
            targets: ["TelegramMedia"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "VP9Hardware", path: "../VP9Hardware"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "NanogramRuntime", path: "../NanogramRuntime"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "AudioRecording", path: "../AudioRecording"),
        .package(name: "GIFPlayer", path: "../GIFPlayer"),
        .package(name: "MediaBoxAsset", path: "../MediaBoxAsset"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "ChunkMediaPlayer", path: "../ChunkMediaPlayer"),
        .package(name: "VideoPreload", path: "../VideoPreload"),
    ],
    targets: [
        .target(name: "AudioFeatureExtraction", path: "AudioFeatureExtraction"),
        .target(name: "ProfileMusicAnalysis", dependencies: ["AudioFeatureExtraction"], path: "ProfileMusicAnalysis"),
        .target(
            name: "TelegramMedia",
            dependencies: ["AudioFeatureExtraction",
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "VP9Hardware", package: "VP9Hardware", condition: nil),
                           .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                           .product(name: "NanogramRuntime", package: "NanogramRuntime", condition: nil),
                           .product(name: "HLSPlayback", package: "HLSPlayback", condition: nil),
                           .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                           .product(name: "AudioRecording", package: "AudioRecording"),
                           .product(name: "GIFPlayer", package: "GIFPlayer"),
                           .product(name: "MediaBoxAsset", package: "MediaBoxAsset"),
                           .product(name: "LottiePlayer", package: "LottiePlayer"),
                           .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                           .product(name: "ChunkMediaPlayer", package: "ChunkMediaPlayer"),
                           .product(name: "VideoPreload", package: "VideoPreload"),
                          ],
            path: "Sources"),
        .testTarget(
            name: "TelegramMediaTests",
            dependencies: [
                "TelegramMedia",
                .product(name: "ChunkMediaPlayer", package: "ChunkMediaPlayer"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/TelegramMediaTests",
            linkerSettings: [
                .unsafeFlags(testLinkerFlags),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedLibrary("z"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
                .linkedLibrary("c++"),
            ]),
    ]
)
