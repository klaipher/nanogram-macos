import Foundation
import Darwin

/// Masks what a text log line might still carry on top of the Remove Sensitive Data setting: email addresses, phone numbers written
/// with a leading "+" and APNs device tokens (64 hex digits). Same rules as the iOS report, plus the token. One instance
/// compiles the patterns once and is used for a whole report; it is only ever called from the report's worker queue.
final class NanogramReportRedactor: @unchecked Sendable {
    private let rules: [(pattern: NSRegularExpression, replacement: String)]

    init() {
        var rules: [(pattern: NSRegularExpression, replacement: String)] = []
        if let email = try? NSRegularExpression(pattern: "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", options: [.caseInsensitive]) {
            rules.append((email, "[email]"))
        }
        if let phone = try? NSRegularExpression(pattern: "\\+\\d[\\d \\-().]{6,}\\d", options: []) {
            rules.append((phone, "[phone]"))
        }
        if let token = try? NSRegularExpression(pattern: "(?<![0-9A-Fa-f])[0-9A-Fa-f]{64}(?![0-9A-Fa-f])", options: []) {
            rules.append((token, "[token]"))
        }
        self.rules = rules
    }

    func redacted(_ text: String) -> String {
        var result = text
        for rule in self.rules {
            let length = (result as NSString).length
            result = rule.pattern.stringByReplacingMatches(in: result, options: [], range: NSRange(location: 0, length: length), withTemplate: rule.replacement)
        }
        return result
    }

    /// Streams `path` through the redactor into the open archive entry, a block of whole lines at a time. Returns false
    /// when the file cannot be read, the archive cannot be written or `isCancelled` says stop.
    func stream(path: String, into writer: NanogramReportSink, isCancelled: () -> Bool) -> Bool {
        var carry = Data()
        let completed = NanogramReportFileReader.read(path: path, blockSize: 256 * 1024, isCancelled: isCancelled) { block in
            carry.append(block)
            guard let lineEnd = carry.lastIndex(of: 0x0A) else {
                if carry.count > 4 * 1024 * 1024 {
                    let line = carry
                    carry = Data()
                    return writer.write(Data(self.redacted(String(decoding: line, as: UTF8.self)).utf8))
                }
                return true
            }
            let complete = carry.prefix(through: lineEnd)
            let rest = carry.suffix(from: carry.index(after: lineEnd))
            carry = Data(rest)
            return writer.write(Data(self.redacted(String(decoding: complete, as: UTF8.self)).utf8))
        }
        guard completed else {
            return false
        }
        if !carry.isEmpty {
            return writer.write(Data(self.redacted(String(decoding: carry, as: UTF8.self)).utf8))
        }
        return true
    }
}

/// Where the report writes entry bytes (the zip writer; a recorder in tests).
protocol NanogramReportSink {
    func write(_ data: Data) -> Bool
}

enum NanogramReportFileReader {
    /// Reads `path` in blocks without following a symbolic link at the end of the path. Returns false when the file
    /// cannot be opened or read, when `body` returns false or when `isCancelled` says stop.
    static func read(path: String, blockSize: Int, isCancelled: () -> Bool, _ body: (Data) -> Bool) -> Bool {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else {
            return false
        }
        defer {
            _ = close(descriptor)
        }
        var buffer = [UInt8](repeating: 0, count: blockSize)
        while true {
            if isCancelled() {
                return false
            }
            let count = buffer.withUnsafeMutableBytes { pointer -> Int in
                return Darwin.read(descriptor, pointer.baseAddress, blockSize)
            }
            if count < 0 {
                if errno == EINTR {
                    continue
                }
                return false
            }
            if count == 0 {
                return true
            }
            if !body(Data(buffer[0 ..< count])) {
                return false
            }
        }
    }
}
