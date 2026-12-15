import Foundation

/// A system diagnostic report of this app or one of its helper processes (crash, hang, spin, disk-writes, CPU resource).
public struct DiagnosticReportFile: Equatable, Sendable {
    public let url: URL
    public let date: Date
    public let size: Int64

    public init(url: URL, date: Date, size: Int64) {
        self.url = url
        self.date = date
        self.size = size
    }
}

/// What a scan could see. `unreadable` lists the folders the process may not list (the sandbox has no exception for them).
public struct DiagnosticReportScan: Equatable, Sendable {
    public let files: [DiagnosticReportFile]
    public let unreadable: [URL]

    public init(files: [DiagnosticReportFile], unreadable: [URL]) {
        self.files = files
        self.unreadable = unreadable
    }
}

/// Finds every report macOS wrote for Nanogram and its XPC services, for the "Send Report" archive. Unlike
/// `CrashReportStore` (which feeds the chat list card and only reads this executable's crashes), this reads all report
/// types and never decides on its own that the folder is off limits: it tries to list it and says what failed.
public enum DiagnosticReportScanner {
    /// `.ips` is the modern format for every kind (crash, hang, spin, disk writes, CPU resource); the others are the older text formats.
    public static let fileExtensions: Set<String> = ["ips", "hang", "spin", "diag", "crash"]

    public static let defaultLimit = 30

    /// The folders macOS writes to: the user's (crashes, hangs) and the system one (resource reports, `.diag`).
    public static func defaultDirectories(home: String = CrashReportStore.userHomeDirectory()) -> [URL] {
        return [
            CrashReportStore.defaultDirectory(home: home),
            URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true),
        ]
    }

    /// Report names start with the process name and a separator: `Nanogram-2026-12-15-101500.ips`,
    /// `Nanogram_2026-12-15-101500_Mac.diskwrites_resource.ips`, `MediaDecodeService-....ips`.
    public static func matches(fileName: String, processNames: [String]) -> Bool {
        let separators: Set<Character> = ["-", "_", " ", "."]
        for name in processNames where !name.isEmpty && fileName.hasPrefix(name) {
            let rest = fileName.dropFirst(name.count)
            if let first = rest.first, separators.contains(first) {
                return true
            }
        }
        return false
    }

    /// A folder that does not exist has no reports; any other failure to list it means the process may not read it.
    public static func listingFailureMeansUnreadable(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
            return false
        }
        if error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            return false
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error {
            return listingFailureMeansUnreadable(underlying)
        }
        return true
    }

    public static func scan(directories: [URL] = defaultDirectories(), processNames: [String], limit: Int = defaultLimit) -> DiagnosticReportScan {
        var files: [DiagnosticReportFile] = []
        var unreadable: [URL] = []
        for directory in directories {
            let contents: [URL]
            do {
                contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])
            } catch {
                if listingFailureMeansUnreadable(error) {
                    unreadable.append(directory)
                }
                continue
            }
            for url in contents where fileExtensions.contains(url.pathExtension) && matches(fileName: url.lastPathComponent, processNames: processNames) {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard FileManager.default.isReadableFile(atPath: url.path) else {
                    continue
                }
                files.append(DiagnosticReportFile(url: url, date: values?.contentModificationDate ?? .distantPast, size: Int64(values?.fileSize ?? 0)))
            }
        }
        files.sort { $0.date != $1.date ? $0.date > $1.date : $0.url.path < $1.url.path }
        return DiagnosticReportScan(files: Array(files.prefix(max(0, limit))), unreadable: unreadable)
    }
}
