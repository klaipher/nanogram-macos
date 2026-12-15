import Foundation
import Zip

public struct NanogramReportDevice: Equatable, Sendable {
    public var model: String
    public var chip: String
    public var systemVersion: String
    public var appVersion: String
    public var buildNumber: String

    public init(model: String, chip: String, systemVersion: String, appVersion: String, buildNumber: String) {
        self.model = model
        self.chip = chip
        self.systemVersion = systemVersion
        self.appVersion = appVersion
        self.buildNumber = buildNumber
    }

    public static func current(bundle: Bundle = .main) -> NanogramReportDevice {
        let info = bundle.infoDictionary
        return NanogramReportDevice(
            model: sysctlString("hw.model") ?? "unknown",
            chip: sysctlString("machdep.cpu.brand_string") ?? "unknown",
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "?",
            buildNumber: info?["CFBundleVersion"] as? String ?? "?"
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

public enum NanogramReportTreatment: Equatable, Sendable {
    /// Streamed into the archive as it is (binary critical logs, JSON, system reports).
    case plain
    /// Text: email addresses, "+" phone numbers and device tokens are masked on the way into the archive.
    case redactedText
}

public struct NanogramReportSection: Equatable, Sendable {
    public let folder: String
    public let title: String
    public let sources: [URL]
    public let treatment: NanogramReportTreatment
    /// Only files whose name starts with one of these (empty: every file).
    public let namePrefixes: [String]
    /// Files of a source folder go straight under `folder` instead of under `folder/<source folder name>`.
    public let flat: Bool
    /// What the README says when the section has no files: "none", or why the section cannot exist on this Mac.
    public let emptyNote: String

    public init(folder: String, title: String, sources: [URL], treatment: NanogramReportTreatment = .plain, namePrefixes: [String] = [], flat: Bool = false, emptyNote: String = "none") {
        self.folder = folder
        self.title = title
        self.sources = sources
        self.treatment = treatment
        self.namePrefixes = namePrefixes
        self.flat = flat
        self.emptyNote = emptyNote
    }
}

public struct NanogramReportEntry: Equatable, Sendable {
    public let sectionIndex: Int
    /// Path inside the archive.
    public let path: String
    public let source: URL
    public let size: Int64
    public let modified: Date
    public let treatment: NanogramReportTreatment
}

public struct NanogramReportPlan: Equatable, Sendable {
    public let sections: [NanogramReportSection]
    /// In archive order: section by section, newest file first.
    public let entries: [NanogramReportEntry]

    public var totalBytes: Int64 {
        return self.entries.reduce(0) { $0 + $1.size }
    }
}

public struct NanogramReportProgress: Equatable, Sendable {
    public var filesDone: Int
    public var filesTotal: Int
    public var bytesDone: Int64
    public var bytesTotal: Int64

    public var fraction: Double {
        if self.bytesTotal > 0 {
            return min(1, max(0, Double(self.bytesDone) / Double(self.bytesTotal)))
        }
        return self.filesTotal > 0 ? min(1, Double(self.filesDone) / Double(self.filesTotal)) : 1
    }
}

public struct NanogramReportLeftOut: Equatable, Sendable {
    public let path: String
    public let size: Int64
    public let reason: String
}

public struct NanogramReportResult: Equatable, Sendable {
    public let archive: URL
    public let archiveBytes: Int64
    public let includedFiles: Int
    public let leftOut: [NanogramReportLeftOut]
}

public enum NanogramReportError: Error, Equatable, Sendable {
    case cancelled
    case cannotCreateArchive
    case cannotWriteArchive
}

private final class NanogramReportZipSink: NanogramReportSink {
    let writer: ZipStreamWriter
    /// Set by the first failed archive write, so a full disk is told apart from an unreadable source file.
    private(set) var failed = false

    init(writer: ZipStreamWriter) {
        self.writer = writer
    }

    func write(_ data: Data) -> Bool {
        if self.failed {
            return false
        }
        if !self.writer.write(data) {
            self.failed = true
            return false
        }
        return true
    }

    func markFailed() {
        self.failed = true
    }
}

public enum NanogramReport {
    public static let includedNote = "Includes crash and hang reports, app logs, call logs, energy and CPU numbers and diagnostic settings. No messages, contacts or phone numbers." //TODOLANG
    public static let readmeFileName = "README.txt"
    public static let settingsFileName = "settings.txt"
    public static let energyFileName = "energy.txt"

    /// The only size limit: the compressed archive. The text and critical logs pack about 8:1, so every log a Mac keeps
    /// (about 70 MB) is under 10 MB; this is a safety net, and Telegram takes 2 GB. Entries are added newest first,
    /// so the oldest are the ones left out.
    public static let defaultMaxArchiveBytes: Int64 = 200 * 1024 * 1024

    /// Largest report offered by Email (mail servers refuse bigger attachments).
    public static let emailByteLimit: Int64 = 20 * 1024 * 1024

    /// Lists the files of every section, newest first inside a section. Reads metadata only.
    public static func plan(sections: [NanogramReportSection]) -> NanogramReportPlan {
        let fileManager = FileManager.default
        var entries: [NanogramReportEntry] = []
        for (index, section) in sections.enumerated() {
            var candidates: [NanogramReportEntry] = []
            var used = Set<String>()
            for source in section.sources {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
                    continue
                }
                let base = isDirectory.boolValue ? source.standardizedFileURL.path : source.deletingLastPathComponent().standardizedFileURL.path
                for file in NanogramLogExportFiles.regularFiles(in: source) {
                    let fileName = file.lastPathComponent
                    if !section.namePrefixes.isEmpty && !section.namePrefixes.contains(where: { fileName.hasPrefix($0) }) {
                        continue
                    }
                    var relative = String(file.standardizedFileURL.path.dropFirst(base.count))
                    if relative.hasPrefix("/") {
                        relative.removeFirst()
                    }
                    if isDirectory.boolValue && !section.flat {
                        relative = source.lastPathComponent + "/" + relative
                    }
                    var name = relative
                    var suffix = 1
                    while used.contains(name) {
                        suffix += 1
                        name = "\(suffix)-\(relative)"
                    }
                    used.insert(name)
                    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    let ext = file.pathExtension.lowercased()
                    let treatment: NanogramReportTreatment = section.treatment == .redactedText && (ext == "json" || ext == "ips" || ext == "zip") ? .plain : section.treatment
                    candidates.append(NanogramReportEntry(sectionIndex: index, path: section.folder + "/" + name, source: file, size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate ?? .distantPast, treatment: treatment))
                }
            }
            candidates.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
            entries.append(contentsOf: candidates)
        }
        return NanogramReportPlan(sections: sections, entries: entries)
    }

    /// Streams the report into ONE zip at `archive`: settings and extra files first, then every planned file (no staging
    /// copy; text logs are masked on the way in), then the README with counts, sizes and date ranges. Stops adding
    /// files when the compressed archive reaches `maxArchiveBytes`. Throws `.cancelled` (and removes the partial
    /// archive) when `control` is cancelled.
    public static func write(plan: NanogramReportPlan, device: NanogramReportDevice, settings: [String], extraFiles: [(name: String, text: String)] = [], headerLines: [String] = [], date: Date = Date(), archive: URL, maxArchiveBytes: Int64 = defaultMaxArchiveBytes, control: NanogramReportControl? = nil) throws -> NanogramReportResult {
        guard let writer = ZipStreamWriter(path: archive.path) else {
            throw NanogramReportError.cannotCreateArchive
        }
        var finished = false
        defer {
            if !finished {
                _ = writer.close()
                try? FileManager.default.removeItem(at: archive)
            }
        }
        let sink = NanogramReportZipSink(writer: writer)
        let redactor = NanogramReportRedactor()

        func addText(_ name: String, _ text: String) throws {
            guard writer.beginEntry(name: name, modified: date), sink.write(Data(text.utf8)) else {
                throw NanogramReportError.cannotWriteArchive
            }
            guard writer.endEntry() else {
                throw NanogramReportError.cannotWriteArchive
            }
        }

        try addText(settingsFileName, settingsFileText(settings))
        for extra in extraFiles {
            try addText(extra.name, extra.text)
        }

        var summaries = plan.sections.map { NanogramReportSectionSummary(title: $0.title, emptyNote: $0.emptyNote) }
        var leftOut: [NanogramReportLeftOut] = []
        var progress = NanogramReportProgress(filesDone: 0, filesTotal: plan.entries.count, bytesDone: 0, bytesTotal: plan.totalBytes)
        control?.report(progress)
        var capReached = false
        var included = 0
        for entry in plan.entries {
            if control?.isCancelled == true {
                throw NanogramReportError.cancelled
            }
            if !capReached && writer.archiveBytes >= maxArchiveBytes {
                capReached = true
            }
            if capReached {
                leftOut.append(NanogramReportLeftOut(path: entry.path, size: entry.size, reason: "over the archive size limit")) //TODOLANG
            } else {
                let before = writer.archiveBytes
                guard writer.beginEntry(name: entry.path, modified: entry.modified, sizeHint: entry.size) else {
                    throw NanogramReportError.cannotWriteArchive
                }
                let isCancelled: () -> Bool = { control?.isCancelled == true }
                let completed: Bool
                switch entry.treatment {
                case .plain:
                    completed = NanogramReportFileReader.read(path: entry.source.path, blockSize: 256 * 1024, isCancelled: isCancelled) { block in
                        return sink.write(block)
                    }
                case .redactedText:
                    completed = redactor.stream(path: entry.source.path, into: sink, isCancelled: isCancelled)
                }
                if !writer.endEntry() {
                    sink.markFailed()
                }
                if control?.isCancelled == true {
                    throw NanogramReportError.cancelled
                }
                if sink.failed {
                    throw NanogramReportError.cannotWriteArchive
                }
                if completed {
                    included += 1
                    summaries[entry.sectionIndex].add(path: entry.path, size: entry.size, modified: entry.modified, compressed: max(0, writer.archiveBytes - before))
                } else {
                    leftOut.append(NanogramReportLeftOut(path: entry.path, size: entry.size, reason: "could not be read completely")) //TODOLANG
                }
            }
            progress.filesDone += 1
            progress.bytesDone += entry.size
            control?.report(progress)
        }
        let text = readme(device: device, headerLines: headerLines, sections: summaries, leftOut: leftOut, extraFiles: [settingsFileName] + extraFiles.map { $0.name }, archiveLimit: maxArchiveBytes, date: date)
        try addText(readmeFileName, text)
        guard writer.close() else {
            throw NanogramReportError.cannotWriteArchive
        }
        finished = true
        return NanogramReportResult(archive: archive, archiveBytes: writer.archiveBytes, includedFiles: included, leftOut: leftOut)
    }

    public static func settingsLines(_ values: [(id: String, value: String)]) -> [String] {
        return values.sorted { $0.id < $1.id }.map { "\($0.id) = \($0.value)" }
    }

    /// `nanogram-report-mac-<build>-<yyyyMMdd-HHmm>-<model>.zip`: the build, the local time and the Mac are in the name, so
    /// reports from several Macs or builds never collide.
    public static func archiveName(device: NanogramReportDevice, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "nanogram-report-mac-\(fileNamePart(device.buildNumber))-\(formatter.string(from: date))-\(fileNamePart(device.model)).zip"
    }

    static func fileNamePart(_ text: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let mapped = String(text.map { allowed.contains($0) ? $0 : "-" })
        return mapped.isEmpty ? "unknown" : mapped
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: date)
    }

    static func sizeText(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1048576.0) //TODOLANG
        }
        if bytes >= 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0) //TODOLANG
        }
        return "\(bytes) B" //TODOLANG
    }
}
