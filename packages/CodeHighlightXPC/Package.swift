// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

let package = Package(
    name: "CodeHighlightXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CodeHighlightXPC", targets: ["CodeHighlightXPC"]),
        .library(name: "CodeHighlightServer", targets: ["CodeHighlightServer"]),
        .executable(name: "CodeHighlightBenchmark", targets: ["CodeHighlightBenchmark"]),
    ],
    targets: [
        .target(name: "CodeHighlightXPC", linkerSettings: [.linkedFramework("IOSurface")]),
        .target(name: "CodeHighlightNative", cxxSettings: [
            .define("BOOST_REGEX_MAX_BLOCKS", to: "1536"),
            .unsafeFlags(["-I" + root.appendingPathComponent("submodules/telegram-ios/third-party/boost_regex/regex/include").path]),
        ]),
        .target(name: "CodeHighlightBootstrap"),
        .target(name: "CodeHighlightServer", dependencies: ["CodeHighlightXPC", "CodeHighlightNative", "CodeHighlightBootstrap"], linkerSettings: [.linkedFramework("Security")]),
        .executableTarget(name: "CodeHighlightBenchmark", dependencies: ["CodeHighlightXPC", "CodeHighlightServer"]),
        .testTarget(name: "CodeHighlightXPCTests", dependencies: ["CodeHighlightXPC", "CodeHighlightServer"]),
    ],
    cxxLanguageStandard: .cxx20
)
