// swift-tools-version:5.5

import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

let headers = root.appendingPathComponent("submodules/tlottie/include").path

let package = Package(
    name: "TLottie",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TLottie", targets: ["TLottie"]),
    ],
    dependencies: [
        .package(name: "RustLibraries", path: "../RustLibraries"),
    ],
    targets: [
        .target(
            name: "TLottie",
            dependencies: [.product(name: "NanogramRustFFI", package: "RustLibraries")],
            path: "Sources/TLottie",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-I\(headers)"]),
            ],
            cxxSettings: [
                .unsafeFlags(["-I\(headers)"]),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                // libnanogram_rust.a is one LTO object with the MTProto engine, whose flate2 uses the system zlib:
                // any image that links it without -dead_strip (a Debug XPC service) needs libz.
                .linkedLibrary("z"),
            ]),
    ],
    cxxLanguageStandard: .gnucxx17
)
