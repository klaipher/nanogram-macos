// swift-tools-version:5.9

import PackageDescription

let strictConcurrencySettings: [SwiftSetting] = [
    .enableUpcomingFeature("StrictConcurrency"),
]

let package = Package(
    name: "AppAnalytics",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AppAnalytics", targets: ["AppAnalytics"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "AppAnalytics",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AppAnalytics",
            swiftSettings: strictConcurrencySettings),
        .testTarget(
            name: "AppAnalyticsTests",
            dependencies: [
                "AppAnalytics",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/AppAnalyticsTests"),
    ]
)
