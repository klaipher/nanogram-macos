// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("AlertsUI", "../AlertsUI"),
    ("SharedCore", "../SharedCore"),
]

let package = Package(
    name: "CrashRecoveryUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CrashRecoveryUI", targets: ["CrashRecoveryUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CrashSignalMarker",
            path: "Sources/CrashSignalMarker"),
        .target(
            name: "CrashRecoveryUI",
            dependencies: [
                "CrashSignalMarker",
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CrashRecoveryUI"),
        .target(
            name: "CrashSignalMarkerTestSupport",
            dependencies: ["CrashSignalMarker"],
            path: "Tests/CrashSignalMarkerTestSupport"),
        .testTarget(
            name: "CrashRecoveryUITests",
            dependencies: ["CrashRecoveryUI", "CrashSignalMarkerTestSupport", .product(name: "rnoise", package: "rnoise")],
            path: "Tests/CrashRecoveryUITests"),
    ]
)
