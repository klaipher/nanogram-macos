import Foundation

/// One README section: what went into the archive from one source, with sizes and the age of the files.
struct NanogramReportSectionSummary {
    let title: String
    let emptyNote: String
    private(set) var files: [(path: String, size: Int64)] = []
    private(set) var compressedBytes: Int64 = 0
    private(set) var newest: Date?
    private(set) var oldest: Date?

    init(title: String, emptyNote: String) {
        self.title = title
        self.emptyNote = emptyNote
    }

    var rawBytes: Int64 {
        return self.files.reduce(0) { $0 + $1.size }
    }

    mutating func add(path: String, size: Int64, modified: Date, compressed: Int64) {
        self.files.append((path, size))
        self.compressedBytes += compressed
        if self.newest == nil || modified > (self.newest ?? .distantPast) {
            self.newest = modified
        }
        if self.oldest == nil || modified < (self.oldest ?? .distantFuture) {
            self.oldest = modified
        }
    }
}

// File contents for developers reading the archive: English only, not shown in the app.
extension NanogramReport {
    static func settingsFileText(_ lines: [String]) -> String {
        return lines.isEmpty ? "No diagnostic settings are registered in this build.\n" : lines.joined(separator: "\n") + "\n"
    }

    static func readme(device: NanogramReportDevice, headerLines: [String], sections: [NanogramReportSectionSummary], leftOut: [NanogramReportLeftOut], extraFiles: [String], archiveLimit: Int64, date: Date) -> String {
        var lines = [
            "Nanogram diagnostic report",
            "",
            "Created: \(timestamp(date))",
            "App: Nanogram macOS \(device.appVersion) (\(device.buildNumber))",
            "Mac model: \(device.model)",
            "Chip: \(device.chip)",
            "macOS: \(device.systemVersion)",
        ]
        lines.append(contentsOf: headerLines)
        lines.append("")
        lines.append("Contents (newest files first; nothing is cut by uncompressed size, only the compressed archive is limited to \(sizeText(archiveLimit)))")
        for section in sections {
            if section.files.isEmpty {
                lines.append("- \(section.title): \(section.emptyNote)")
                continue
            }
            var line = "- \(section.title): \(section.files.count) file(s), \(sizeText(section.rawBytes)) (about \(sizeText(section.compressedBytes)) compressed)"
            if let newest = section.newest, let oldest = section.oldest {
                line += ", \(timestamp(oldest)) to \(timestamp(newest))"
            }
            lines.append(line)
            for file in section.files {
                lines.append("    \(file.path) (\(file.size) bytes)")
            }
        }
        if !leftOut.isEmpty {
            lines.append("Left out:")
            for file in leftOut {
                lines.append("    \(file.path) (\(file.size) bytes): \(file.reason)")
            }
        }
        for name in extraFiles {
            lines.append("- \(name)")
        }
        lines.append("")
        lines.append("Includes device and app details, CPU and energy numbers, app and extension logs, call logs, and crash and MetricKit reports. No contacts or contact lists. Message text is left out of the logs while Remove Sensitive Data is on; phone numbers and emails are masked in the text logs.")
        lines.append("Phone numbers (+...), email addresses and 64-digit hex device tokens in the text logs and call logs (not the critical logs, MetricKit and system reports) are replaced by [phone], [email] and [token].")
        lines.append("Not included: message text, contact lists, phone numbers beyond what the logs already redact.")
        return lines.joined(separator: "\n") + "\n"
    }
}
