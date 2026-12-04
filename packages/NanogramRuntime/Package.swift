// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "NanogramRuntime",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NanogramRuntime", targets: ["NanogramRuntime"]),
    ],
    dependencies: [
        .package(name: "NanogramDebug", path: "../NanogramDebug"),
        .package(name: "NanogramFeatures", path: "../NanogramFeatures"),
        // DiskWriteAccounting is inside SharedCore (through Postbox); depending on it directly made Xcode build it, and
        // SwiftSignalKit with it, as frameworks of their own outside SharedCore.
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(name: "NanogramRuntime", dependencies: [.product(name: "NanogramDebug", package: "NanogramDebug", condition: nil), .product(name: "NanogramFeatures", package: "NanogramFeatures", condition: nil), .product(name: "SharedCore", package: "SharedCore", condition: nil)], path: "Sources/NanogramRuntime", linkerSettings: [.linkedFramework("IOKit")]),
        .testTarget(name: "NanogramRuntimeTests", dependencies: ["NanogramRuntime", .product(name: "NanogramDebug", package: "NanogramDebug", condition: nil), .product(name: "NanogramFeatures", package: "NanogramFeatures", condition: nil), .product(name: "SharedCore", package: "SharedCore", condition: nil)], path: "Tests/NanogramRuntimeTests"),
    ]
)
