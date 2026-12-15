import XCTest
@testable import CrashReports

final class DiagnosticReportScannerTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("DiagnosticReportScannerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    @discardableResult
    private func write(_ name: String, age: TimeInterval = 0) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("report".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 - age)], ofItemAtPath: url.path)
        return url
    }

    func testNamesMatchTheProcessFollowedBySeparator() {
        let names = ["Nanogram", "MediaDecodeService"]
        for name in ["Nanogram-2026-12-15-101500.ips", "Nanogram_2026-12-15-101500_Mac.diskwrites_resource.ips", "MediaDecodeService-2026-12-15-101500.ips", "Nanogram.hang"] {
            XCTAssertTrue(DiagnosticReportScanner.matches(fileName: name, processNames: names), name)
        }
        for name in ["NanogramDecoder-2026.ips", "Safari-2026.ips", "Nano-2026.ips", "-2026.ips", "Nanogram"] {
            XCTAssertFalse(DiagnosticReportScanner.matches(fileName: name, processNames: names), name)
        }
        XCTAssertFalse(DiagnosticReportScanner.matches(fileName: "Nanogram-1.ips", processNames: [""]))
    }

    func testEveryReportTypeOfTheAppAndItsServicesIsFoundNewestFirst() throws {
        try write("Nanogram-crash.ips", age: 300)
        try write("Nanogram_hang.hang", age: 200)
        try write("Nanogram_spin.spin", age: 100)
        try write("MediaDecodeService-crash.ips", age: 0)
        try write("Nanogram_disk.diskwrites_resource.ips", age: 400)
        try write("Nanogram_cpu.cpu_resource.ips", age: 500)
        try write("Nanogram.diag", age: 600)
        try write("Safari-crash.ips")
        try write("Nanogram-notes.txt")
        let scan = DiagnosticReportScanner.scan(directories: [directory], processNames: ["Nanogram", "MediaDecodeService"])
        XCTAssertEqual(scan.files.map { $0.url.lastPathComponent }, ["MediaDecodeService-crash.ips", "Nanogram_spin.spin", "Nanogram_hang.hang", "Nanogram-crash.ips", "Nanogram_disk.diskwrites_resource.ips", "Nanogram_cpu.cpu_resource.ips", "Nanogram.diag"])
        XCTAssertEqual(scan.files.first?.size, 6)
        XCTAssertTrue(scan.unreadable.isEmpty)
    }

    func testOnlyTheNewestAreKept() throws {
        for index in 0 ..< 40 {
            try write("Nanogram-\(index).ips", age: Double(index))
        }
        let scan = DiagnosticReportScanner.scan(directories: [directory], processNames: ["Nanogram"])
        XCTAssertEqual(scan.files.count, DiagnosticReportScanner.defaultLimit)
        XCTAssertEqual(scan.files.first?.url.lastPathComponent, "Nanogram-0.ips")
        XCTAssertEqual(DiagnosticReportScanner.scan(directories: [directory], processNames: ["Nanogram"], limit: 3).files.count, 3)
    }

    func testAMissingFolderIsNotUnreadableButAFolderThatCannotBeListedIs() throws {
        let missing = directory.appendingPathComponent("missing", isDirectory: true)
        XCTAssertEqual(DiagnosticReportScanner.scan(directories: [missing], processNames: ["Nanogram"]), DiagnosticReportScan(files: [], unreadable: []))
        let notAFolder = try write("plain-file")
        XCTAssertEqual(DiagnosticReportScanner.scan(directories: [notAFolder], processNames: ["Nanogram"]).unreadable, [notAFolder])
        XCTAssertFalse(DiagnosticReportScanner.listingFailureMeansUnreadable(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)))
        XCTAssertFalse(DiagnosticReportScanner.listingFailureMeansUnreadable(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))))
        XCTAssertTrue(DiagnosticReportScanner.listingFailureMeansUnreadable(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)))
        XCTAssertTrue(DiagnosticReportScanner.listingFailureMeansUnreadable(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
    }
}
