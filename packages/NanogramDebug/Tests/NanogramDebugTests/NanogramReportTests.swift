import XCTest
import Zip
@testable import NanogramLogExport

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [NanogramReportProgress] = []

    func add(_ progress: NanogramReportProgress) {
        self.lock.lock()
        self.values.append(progress)
        self.lock.unlock()
    }

    var all: [NanogramReportProgress] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.values
    }
}

final class NanogramReportTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
    private let device = NanogramReportDevice(model: "Mac15,6", chip: "Apple M3 Pro", systemVersion: "Version 27.2", appVersion: "13.2.0", buildNumber: "202611141200")

    override func setUpWithError() throws {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("NanogramReportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.directory)
    }

    @discardableResult
    private func write(_ text: String, _ path: String, age: TimeInterval = 0) throws -> URL {
        let url = self.directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 - age)], ofItemAtPath: url.path)
        return url
    }

    private func names(in directory: URL) -> [String] {
        let files = NanogramLogExportFiles.regularFiles(in: directory)
        return files.map { String($0.standardizedFileURL.path.dropFirst(directory.standardizedFileURL.path.count + 1)) }.sorted()
    }

    private func report(_ sections: [NanogramReportSection], settings: [String] = [], extraFiles: [(name: String, text: String)] = [], headerLines: [String] = [], maxArchiveBytes: Int64 = NanogramReport.defaultMaxArchiveBytes, control: NanogramReportControl? = nil) throws -> (result: NanogramReportResult, unpacked: URL) {
        let archive = self.directory.appendingPathComponent("out-\(UUID().uuidString.prefix(6)).zip")
        let result = try NanogramReport.write(plan: NanogramReport.plan(sections: sections), device: self.device, settings: settings, extraFiles: extraFiles, headerLines: headerLines, archive: archive, maxArchiveBytes: maxArchiveBytes, control: control)
        let unpacked = self.directory.appendingPathComponent("unpacked-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try Zip.unzipFile(archive, destination: unpacked, overwrite: true, password: nil)
        return (result, unpacked)
    }

    private func readme(_ unpacked: URL) throws -> String {
        return try String(contentsOf: unpacked.appendingPathComponent("README.txt"), encoding: .utf8)
    }

    func testReportIsTheOnlyKindAndHasANote() {
        let spec = NanogramLogExportSpec(kind: .fullReport, appVersion: "13.2.0", buildNumber: "1")
        XCTAssertEqual(NanogramLogExportKind.allCases, [.fullReport])
        XCTAssertEqual(spec.menuTitle, "Send Report")
        XCTAssertEqual(spec.includedNote, NanogramReport.includedNote)
        XCTAssertEqual(spec.subject, "Nanogram macOS report (13.2.0 (1))")
    }

    func testArchiveNameCarriesTheBuildTheTimeAndTheMac() throws {
        let name = NanogramReport.archiveName(device: NanogramReportDevice(model: "Mac16,1", chip: "", systemVersion: "", appVersion: "13.4.0", buildNumber: "202612082012"), date: Date(timeIntervalSince1970: 1_800_000_000))
        let pattern = try NSRegularExpression(pattern: "^nanogram-report-mac-202612082012-\\d{8}-\\d{4}-Mac16-1\\.zip$")
        XCTAssertNotNil(pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)), name)
        XCTAssertEqual(NanogramReport.fileNamePart("a b/c"), "a-b-c")
        XCTAssertEqual(NanogramReport.fileNamePart(""), "unknown")
    }

    func testPlanListsNewestFirstWithoutAnySizeLimit() throws {
        try self.write("old", "logs/critlog-1.txt", age: 100)
        try self.write("new", "logs/critlog-2.txt", age: 10)
        try self.write("text", "logs/log-1.txt")
        try self.write("{}", "logs/disk-writes.json")
        let logs = self.directory.appendingPathComponent("logs", isDirectory: true)
        let big = logs.appendingPathComponent("critlog-3.txt")
        try Data(count: 12 * 1024 * 1024).write(to: big)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 - 50)], ofItemAtPath: big.path)
        let plan = NanogramReport.plan(sections: [
            NanogramReportSection(folder: "critical-logs", title: "Critical logs", sources: [logs], namePrefixes: ["critlog-"], flat: true),
            NanogramReportSection(folder: "logs", title: "App logs", sources: [logs], treatment: .redactedText, namePrefixes: ["log-"], flat: true),
            NanogramReportSection(folder: "metrickit", title: "MetricKit", sources: [logs.appendingPathComponent("disk-writes.json"), self.directory.appendingPathComponent("missing")]),
        ])
        XCTAssertEqual(plan.entries.map(\.path), ["critical-logs/critlog-2.txt", "critical-logs/critlog-3.txt", "critical-logs/critlog-1.txt", "logs/log-1.txt", "metrickit/disk-writes.json"])
        XCTAssertEqual(plan.entries[1].size, 12 * 1024 * 1024)
        XCTAssertEqual(plan.entries.map(\.treatment), [.plain, .plain, .plain, .redactedText, .plain])
        let twelveMegabytes: Int64 = 12 * 1024 * 1024
        let smallFiles: Int64 = 3 + 3 + 4 + 2
        XCTAssertEqual(plan.totalBytes, twelveMegabytes + smallFiles)
    }

    func testSourceFolderNameIsKeptUnlessTheSectionIsFlat() throws {
        let call = try self.write("call", "calls/call-1.log")
        let group = try self.write("group", "group-calls/log-1.log")
        let plan = NanogramReport.plan(sections: [NanogramReportSection(folder: "call-logs", title: "Call logs", sources: [call.deletingLastPathComponent(), group.deletingLastPathComponent()], treatment: .redactedText)])
        XCTAssertEqual(plan.entries.map(\.path).sorted(), ["call-logs/calls/call-1.log", "call-logs/group-calls/log-1.log"])
    }

    func testSameNamedFilesFromTwoSourcesDoNotOverwrite() throws {
        let first = try self.write("one", "a/call.log")
        let second = try self.write("two", "b/call.log")
        let output = try self.report([NanogramReportSection(folder: "call-logs", title: "Call logs", sources: [first, second])])
        XCTAssertEqual(self.names(in: output.unpacked).filter { $0.hasPrefix("call-logs/") }, ["call-logs/2-call.log", "call-logs/call.log"])
    }

    func testReportIsOneZipWithEverySectionSettingsAndAReadme() throws {
        let logs = self.directory.appendingPathComponent("logs", isDirectory: true)
        try self.write("critical", "logs/critlog-1.txt")
        try self.write("log", "logs/log-1.txt")
        try self.write("{}", "logs/disk-writes.json")
        let crash = try self.write("crash", "Nanogram-1.ips", age: 5)
        let output = try self.report([
            NanogramReportSection(folder: "crash-reports", title: "Crash reports", sources: [crash]),
            NanogramReportSection(folder: "critical-logs", title: "Critical logs", sources: [logs], namePrefixes: ["critlog-"], flat: true),
            NanogramReportSection(folder: "metrickit", title: "MetricKit reports", sources: []),
            NanogramReportSection(folder: "logs", title: "App logs", sources: [logs], treatment: .redactedText, namePrefixes: ["log-"], flat: true),
        ], settings: ["a = on"], extraFiles: [(NanogramReport.energyFileName, "energy text")], headerLines: ["Log to File: off"])

        XCTAssertEqual(self.names(in: output.unpacked), ["README.txt", "crash-reports/Nanogram-1.ips", "critical-logs/critlog-1.txt", "energy.txt", "logs/log-1.txt", "settings.txt"])
        XCTAssertEqual(output.result.includedFiles, 3)
        XCTAssertEqual(output.result.leftOut, [])
        XCTAssertGreaterThan(output.result.archiveBytes, 0)
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("settings.txt"), encoding: .utf8), "a = on\n")
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("energy.txt"), encoding: .utf8), "energy text")
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("critical-logs/critlog-1.txt"), encoding: .utf8), "critical")
        let readme = try self.readme(output.unpacked)
        for expected in ["Nanogram macOS 13.2.0 (202611141200)", "Mac model: Mac15,6", "Chip: Apple M3 Pro", "macOS: Version 27.2", "Log to File: off", "Crash reports: 1 file(s)", "Critical logs: 1 file(s)", "MetricKit reports: none", "App logs: 1 file(s)", "compressed", "2027-01-15T08:00:00Z", "critical-logs/critlog-1.txt (8 bytes)", "settings.txt", "energy.txt", "No contacts or contact lists", "replaced by [phone], [email] and [token]", "Not included: message text"] {
            XCTAssertTrue(readme.contains(expected), expected)
        }
    }

    func testEmptyReportStillHasTheReadmeAndSaysWhyASectionIsEmpty() throws {
        let output = try self.report([
            NanogramReportSection(folder: "crash-reports", title: "Crash reports", sources: [self.directory.appendingPathComponent("missing")], emptyNote: "unavailable in this build (the app is not allowed to read /Library/Logs/DiagnosticReports)"),
            NanogramReportSection(folder: "logs", title: "App logs", sources: [], emptyNote: "none (Log to File is off)"),
        ])
        XCTAssertEqual(self.names(in: output.unpacked), ["README.txt", "settings.txt"])
        let readme = try self.readme(output.unpacked)
        XCTAssertTrue(readme.contains("- Crash reports: unavailable in this build (the app is not allowed to read /Library/Logs/DiagnosticReports)"))
        XCTAssertTrue(readme.contains("- App logs: none (Log to File is off)"))
        XCTAssertFalse(readme.contains("Crash reports: none"))
    }

    func testBigFilesAreNotCutByUncompressedSize() throws {
        let big = self.directory.appendingPathComponent("logs/log-big.txt")
        try FileManager.default.createDirectory(at: big.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = Data("2026-12-15 10:00:00 Postbox: a line of the log that compresses very well\n".utf8)
        var content = Data()
        while content.count < 24 * 1024 * 1024 {
            content.append(line)
        }
        try content.write(to: big)
        let output = try self.report([NanogramReportSection(folder: "logs", title: "App logs", sources: [big], treatment: .redactedText)])
        XCTAssertEqual(output.result.leftOut, [])
        let unpacked = try Data(contentsOf: output.unpacked.appendingPathComponent("logs/log-big.txt"))
        XCTAssertEqual(unpacked.count, content.count)
        XCTAssertLessThan(output.result.archiveBytes, 4 * 1024 * 1024)
    }

    func testOnlyTheCompressedArchiveIsLimitedAndTheOldestFilesAreLeftOut() throws {
        var random = SystemRandomNumberGenerator()
        for (name, age) in [("new.bin", 0.0), ("middle.bin", 100.0), ("old.bin", 200.0)] {
            let url = self.directory.appendingPathComponent("logs/\(name)")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((0 ..< 300_000).map { _ in UInt8.random(in: 0 ... 255, using: &random) }).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 - age)], ofItemAtPath: url.path)
        }
        let logs = self.directory.appendingPathComponent("logs", isDirectory: true)
        let output = try self.report([NanogramReportSection(folder: "logs", title: "App logs", sources: [logs], flat: true)], maxArchiveBytes: 400_000)
        XCTAssertEqual(output.result.leftOut.map(\.path), ["logs/old.bin"])
        XCTAssertEqual(output.result.leftOut.first?.reason, "over the archive size limit")
        XCTAssertEqual(self.names(in: output.unpacked).filter { $0.hasPrefix("logs/") }, ["logs/middle.bin", "logs/new.bin"])
        let readme = try self.readme(output.unpacked)
        XCTAssertTrue(readme.contains("logs/old.bin (300000 bytes): over the archive size limit"))
    }

    func testTextLogsAndCallLogsAreMaskedButCriticalLogsAndSystemReportsAreNot() throws {
        let token = String(repeating: "ab12", count: 16)
        let text = "mail ada@example.com phone +1 555 010 0199 deviceToken: \(token) end\nsecond line\n"
        try self.write(text, "logs/log-1.txt")
        try self.write(text, "logs/critlog-1.txt")
        try self.write(text, "calls/call-1.log")
        try self.write("{\"mail\":\"ada@example.com\"}", "calls/call-1.log.json")
        try self.write(text, "Nanogram-1.ips")
        let logs = self.directory.appendingPathComponent("logs", isDirectory: true)
        let output = try self.report([
            NanogramReportSection(folder: "crash-reports", title: "Crash reports", sources: [self.directory.appendingPathComponent("Nanogram-1.ips")]),
            NanogramReportSection(folder: "critical-logs", title: "Critical", sources: [logs], namePrefixes: ["critlog-"], flat: true),
            NanogramReportSection(folder: "call-logs", title: "Calls", sources: [self.directory.appendingPathComponent("calls", isDirectory: true)], treatment: .redactedText, flat: true),
            NanogramReportSection(folder: "logs", title: "App logs", sources: [logs], treatment: .redactedText, namePrefixes: ["log-"], flat: true),
        ])
        let masked = "mail [email] phone [phone] deviceToken: [token] end\nsecond line\n"
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("logs/log-1.txt"), encoding: .utf8), masked)
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("call-logs/call-1.log"), encoding: .utf8), masked)
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("call-logs/call-1.log.json"), encoding: .utf8), "{\"mail\":\"ada@example.com\"}")
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("critical-logs/critlog-1.txt"), encoding: .utf8), text)
        XCTAssertEqual(try String(contentsOf: output.unpacked.appendingPathComponent("crash-reports/Nanogram-1.ips"), encoding: .utf8), text)
    }

    func testRedactorMasksEmailPhoneAndTokenOnly() {
        let redactor = NanogramReportRedactor()
        XCTAssertEqual(redactor.redacted("a@b.co +49 170 1234567; token=\(String(repeating: "0", count: 64)) ok"), "[email] [phone]; token=[token] ok")
        XCTAssertEqual(redactor.redacted("version 13.4.0 build 202612082012 hash \(String(repeating: "f", count: 40))"), "version 13.4.0 build 202612082012 hash \(String(repeating: "f", count: 40))")
        XCTAssertEqual(redactor.redacted(String(repeating: "a", count: 65)), String(repeating: "a", count: 65))
    }

    func testRedactionAcrossReadBlocksKeepsEveryLine() throws {
        var content = ""
        for index in 0 ..< 20_000 {
            content += "line \(index) from ada\(index)@example.com done\n"
        }
        content += "last line without a newline ada@example.com"
        let log = try self.write(content, "logs/log-big.txt")
        let output = try self.report([NanogramReportSection(folder: "logs", title: "App logs", sources: [log], treatment: .redactedText)])
        let text = try String(contentsOf: output.unpacked.appendingPathComponent("logs/log-big.txt"), encoding: .utf8)
        XCTAssertFalse(text.contains("@"))
        XCTAssertEqual(text.components(separatedBy: "\n").count, 20_001)
        XCTAssertTrue(text.hasPrefix("line 0 from [email] done\n"))
        XCTAssertTrue(text.hasSuffix("last line without a newline [email]"))
    }

    func testCancelRemovesThePartialArchive() throws {
        let log = try self.write("log", "logs/log-1.txt")
        let control = NanogramReportControl()
        control.cancel()
        let archive = self.directory.appendingPathComponent("cancelled.zip")
        XCTAssertThrowsError(try NanogramReport.write(plan: NanogramReport.plan(sections: [NanogramReportSection(folder: "logs", title: "App logs", sources: [log])]), device: self.device, settings: [], archive: archive, control: control)) { error in
            XCTAssertEqual(error as? NanogramReportError, .cancelled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }

    func testProgressCountsFilesAndBytesUpToTheEnd() throws {
        let first = try self.write(String(repeating: "a", count: 100), "logs/log-1.txt", age: 10)
        let second = try self.write(String(repeating: "b", count: 300), "logs/log-2.txt")
        let recorder = ProgressRecorder()
        let control = NanogramReportControl(onProgress: { recorder.add($0) })
        _ = try self.report([NanogramReportSection(folder: "logs", title: "App logs", sources: [first, second])], control: control)
        let all = recorder.all
        XCTAssertEqual(all.first, NanogramReportProgress(filesDone: 0, filesTotal: 2, bytesDone: 0, bytesTotal: 400))
        XCTAssertEqual(all.last, NanogramReportProgress(filesDone: 2, filesTotal: 2, bytesDone: 400, bytesTotal: 400))
        XCTAssertEqual(all.last?.fraction, 1)
        XCTAssertEqual(all.map(\.bytesDone), [0, 300, 400])
        XCTAssertEqual(nanogramReportProgressText(all[1]), "Preparing report 75% (1 of 2 files)")
    }

    func testStreamWriterWritesEntriesFromSeveralBuffers() throws {
        let archive = self.directory.appendingPathComponent("stream.zip")
        let writer = try XCTUnwrap(ZipStreamWriter(path: archive.path))
        XCTAssertTrue(writer.beginEntry(name: "a/one.txt", modified: Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertTrue(writer.write(Data("hello ".utf8)))
        XCTAssertTrue(writer.write(Data("world".utf8)))
        XCTAssertTrue(writer.beginEntry(name: "two.txt", modified: nil))
        XCTAssertTrue(writer.write(Data("second".utf8)))
        XCTAssertTrue(writer.close())
        XCTAssertTrue(writer.close())
        XCTAssertFalse(writer.beginEntry(name: "late.txt", modified: nil))
        let unpacked = self.directory.appendingPathComponent("stream", isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try Zip.unzipFile(archive, destination: unpacked, overwrite: true, password: nil)
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("a/one.txt"), encoding: .utf8), "hello world")
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("two.txt"), encoding: .utf8), "second")
        XCTAssertNil(ZipStreamWriter(path: self.directory.appendingPathComponent("no-such-folder/x.zip").path))
    }

    func testSettingsLinesAreSortedAndCarryNoPersonalData() {
        XCTAssertEqual(NanogramReport.settingsLines([("b", "off"), ("a", "on")]), ["a = on", "b = off"])
        XCTAssertFalse(NanogramReport.includedNote.lowercased().contains("telegram"))
    }

    func testDeviceDescribesThisMac() {
        let current = NanogramReportDevice.current()
        XCTAssertFalse(current.model.isEmpty)
        XCTAssertFalse(current.systemVersion.isEmpty)
    }
}
