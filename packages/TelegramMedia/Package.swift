// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// The native libraries the TelegramMedia tests link (the same set as the ChatUI tests); build them with `tg frameworks`.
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
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "TelegramMedia",
            targets: ["TelegramMedia"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding"),
        .package(name: "TelegramVoip", path: "../../submodules/telegram-ios/submodules/TelegramVoip"),
        .package(name: "VP9Hardware", path: "../VP9Hardware"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "VoiceRecorderInput", path: "../VoiceRecorderInput"),
        .package(name: "NanogramRuntime", path: "../NanogramRuntime"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(name: "AudioFeatureExtraction", path: "AudioFeatureExtraction"),
        .target(name: "ProfileMusicAnalysis", dependencies: ["AudioFeatureExtraction"], path: "ProfileMusicAnalysis"),
        .target(
            name: "TelegramMedia",
            dependencies: ["AudioFeatureExtraction",
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "VP9Hardware", package: "VP9Hardware", condition: nil),
                           .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                           .product(name: "OpusBinding", package: "OpusBinding", condition: nil),
                           .product(name: "TelegramVoip", package: "TelegramVoip", condition: nil),
                           .product(name: "VoiceRecorderInput", package: "VoiceRecorderInput", condition: nil),
                           .product(name: "NanogramRuntime", package: "NanogramRuntime", condition: nil),
                           .product(name: "HLSPlayback", package: "HLSPlayback", condition: nil),
                           .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                          ],
            path: "Sources"),
        // Frame cache, tinted emoji cache, webm decoder, GIF tile pool and chunk player tests (from the former
        // tools/perflab/LottieCacheLab).
        .testTarget(
            name: "TelegramMediaTests",
            dependencies: [
                "TelegramMedia",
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
