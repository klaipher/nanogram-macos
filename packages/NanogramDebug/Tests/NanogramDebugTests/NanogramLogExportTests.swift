import XCTest
@testable import NanogramLogExport

final class NanogramLogExportTests: XCTestCase {
    private let version = "13.1.0"
    private let build = "202611031630"
    private var directory = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("NanogramLogExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.directory)
    }

    func testTheReportSpecIsNamedNanogram() {
        let spec = NanogramLogExportSpec(kind: .fullReport, appVersion: self.version, buildNumber: self.build)
        XCTAssertEqual(spec.what, "Report")
        XCTAssertEqual(spec.menuTitle, "Send Report")
        XCTAssertEqual(spec.subject, "Nanogram macOS report (13.1.0 (202611031630))")
        XCTAssertEqual(spec.unavailableText, "Report isn't available in this edition.")
        XCTAssertEqual(NanogramLogExportSpec.diskWriteLedgerFileName, "disk-writes.json")
        for text in [spec.what, spec.menuTitle, spec.subject, NanogramReport.includedNote] {
            XCTAssertFalse(text.lowercased().contains("telegram"), text)
        }
    }

    func testThereAreNoPerLogExportsLeft() {
        XCTAssertEqual(NanogramLogExportKind.allCases.map(\.rawValue), ["fullReport"])
    }

    func testDestinations() {
        XCTAssertEqual(nanogramLogExportDestinations(canSendInApp: true), [.nanogram, .email, .otherApps, .saveToFolder])
        XCTAssertEqual(nanogramLogExportDestinations(canSendInApp: false), [.email, .otherApps, .saveToFolder])
        XCTAssertEqual(NanogramLogExportDestination.allCases.map(\.title), ["Send via Nanogram…", "Send via Email…", "Other Apps…", "Save to…"])
        for destination in NanogramLogExportDestination.allCases {
            XCTAssertFalse(destination.title.lowercased().contains("telegram"))
        }
    }

    func testBigReportsAreNotOfferedByEmail() throws {
        let small = self.directory.appendingPathComponent("small.zip")
        try Data(count: 1024).write(to: small)
        let big = self.directory.appendingPathComponent("big.zip")
        try Data(count: Int(NanogramReport.emailByteLimit) + 1).write(to: big)
        XCTAssertFalse(nanogramLogExportFilesAreTooBigForEmail([small]))
        XCTAssertTrue(nanogramLogExportFilesAreTooBigForEmail([big]))
        XCTAssertTrue(nanogramLogExportFilesAreTooBigForEmail([small, big]))
    }

    func testExportDirectoriesArePrunedAfterAWeek() throws {
        let now = Date()
        let old = try NanogramLogExportFiles.makeDirectory(root: self.directory)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-8 * 24 * 60 * 60)], ofItemAtPath: old.path)
        let recent = try NanogramLogExportFiles.makeDirectory(root: self.directory)
        NanogramLogExportFiles.prune(root: self.directory, now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
    }

    @MainActor
    func testGateIgnoresRepeatedStarts() {
        let gate = NanogramLogExportGate()
        XCTAssertTrue(gate.begin())
        XCTAssertTrue(gate.isRunning)
        XCTAssertFalse(gate.begin())
        gate.end()
        XCTAssertFalse(gate.isRunning)
        XCTAssertTrue(gate.begin())
    }

    func testNoExportGoesToAFixedPeer() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let paths = [
            "packages/CrashReports/Sources/CrashReports/CrashReportStore.swift",
            "packages/CrashReports/Sources/CrashReports/DiagnosticReportScanner.swift",
            "packages/SettingsUI/Sources/SettingsUI/NanogramOptionsLoomLibrary.swift",
            "packages/SettingsUI/Sources/SettingsUI/DeveloperLoomLibrary.swift",
            "packages/SettingsUI/Sources/SettingsUI/DeveloperHooks.swift",
            "Telegram-Mac/packages-integration/hooks/ChatListUIHooksInstall.swift",
            "Telegram-Mac/packages-integration/hooks/DeveloperHooksInstall.swift",
            "Telegram-Mac/packages-integration/hooks/NanogramLogExportHooksInstall.swift",
        ]
        var sources: [String: String] = [:]
        for path in paths {
            sources[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        for directory in ["packages/NanogramDebug/Sources/NanogramLogExport", "packages/NanogramDebug/Sources/NanogramDebugUI"] {
            for name in try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(directory).path) where name.hasSuffix(".swift") {
                let path = directory + "/" + name
                sources[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            }
        }
        XCTAssertTrue(sources.keys.contains("packages/NanogramDebug/Sources/NanogramLogExport/NanogramLogExport.swift"))
        for (path, text) in sources {
            for forbidden in ["resolvePeerByName", "crashReportsBotUsername", "crashReportCouldNotOpenBot", "updater_bot", "CrashReportsBot", "PreviewSenderController", "PeerId(", "EnginePeer.Id("] {
                XCTAssertFalse(text.contains(forbidden), "\(path) contains \(forbidden)")
            }
            if !path.contains("/NanogramLogExport/") {
                for sending in ["NSSharingService", "NSOpenPanel", "NSSavePanel"] {
                    XCTAssertFalse(text.contains(sending), "\(path) shares logs on its own (\(sending)); use NanogramLogExport.present")
                }
            }
        }
        XCTAssertTrue(sources["Telegram-Mac/packages-integration/hooks/ChatListUIHooksInstall.swift", default: ""].contains("NanogramLogExport.present(kind: .fullReport"))
        XCTAssertTrue(sources["Telegram-Mac/packages-integration/hooks/DeveloperHooksInstall.swift", default: ""].contains("NanogramLogExport.present(kind: .fullReport"))
        XCTAssertTrue(sources["packages/SettingsUI/Sources/SettingsUI/NanogramOptionsLoomLibrary.swift", default: ""].contains("DeveloperHooks.shared.logExports"))
    }
}
