// swift-tools-version:5.9

import PackageDescription

let strictConcurrencySettings: [SwiftSetting] = [
    .enableUpcomingFeature("StrictConcurrency"),
]

let package = Package(
    name: "CrashReports",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CrashReports", targets: ["CrashReports"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "CrashReports",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/CrashReports",
            swiftSettings: strictConcurrencySettings),
        .testTarget(
            name: "CrashReportsTests",
            dependencies: ["CrashReports"],
            path: "Tests/CrashReportsTests"),
    ]
)
