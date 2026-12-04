// swift-tools-version:6.2

import PackageDescription

let nanogramSwiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "LocalAudioTranscription",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LocalAudioTranscription", targets: ["LocalAudioTranscription"]),
    ],
    dependencies: [
        // Core libraries come through SharedCore (13.3): a direct dependency on the SignalKit package made Xcode build
        // SwiftSignalKit as a framework of its own and leave it out of SharedCore, so the share extension could not link it.
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding"),
        .package(name: "VoiceRecorderInput", path: "../VoiceRecorderInput"),
        .package(name: "NanogramDebug", path: "../NanogramDebug"),
    ],
    targets: [
        .target(
            name: "LocalAudioTranscription",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore", condition: nil),
                .product(name: "OpusBinding", package: "OpusBinding", condition: nil),
                .product(name: "NanogramDebug", package: "NanogramDebug", condition: nil),
            ],
            path: "Sources/LocalAudioTranscription",
            swiftSettings: nanogramSwiftSettings),
        .testTarget(
            name: "LocalAudioTranscriptionTests",
            dependencies: [
                "LocalAudioTranscription",
                .product(name: "VoiceRecorderInput", package: "VoiceRecorderInput"),
                .product(name: "NanogramDebug", package: "NanogramDebug"),
            ],
            path: "Tests/LocalAudioTranscriptionTests",
            linkerSettings: [.unsafeFlags(["-L", "../../core-xprojects/libopus/build/libopus/lib", "-lopus"])]),
    ],
    swiftLanguageModes: [.v6]
)
