//
//  ZipStreamWriter.swift
//  Zip
//
//  Nanogram: writes one archive entry by entry, from any number of buffers, without staging the content anywhere.
//  `Zip.zipFiles` needs every file on disk first and refuses more than 1.5 GB; this one only keeps the entry open.
//

import Foundation
import minizip

public final class ZipStreamWriter {
    public let path: String
    private var handle: zipFile?
    private var entryIsOpen = false

    /// Creates (or replaces) the archive at `path`. Returns nil when the file cannot be created.
    public init?(path: String) {
        guard let opened = zipOpen64(path, APPEND_STATUS_CREATE) else {
            return nil
        }
        self.path = path
        self.handle = opened
    }

    deinit {
        _ = self.close()
    }

    /// Size of the archive file on disk so far (the entry being written may still sit in the stdio buffer).
    public var archiveBytes: Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: self.path)
        return (attributes?[FileAttributeKey.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Starts a new entry. Ends the previous one if it is still open. `sizeHint` is the uncompressed size when known:
    /// from 4 GB the entry gets zip64 headers (the 32-bit ones would be broken).
    @discardableResult
    public func beginEntry(name: String, modified: Date?, sizeHint: Int64 = 0) -> Bool {
        guard let handle = self.handle else {
            return false
        }
        self.endEntry()
        var info = zip_fileinfo(tmz_date: tm_zip(tm_sec: 0, tm_min: 0, tm_hour: 0, tm_mday: 0, tm_mon: 0, tm_year: 0), dosDate: 0, internal_fa: 0, external_fa: 0)
        if let modified = modified {
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: modified)
            info.tmz_date.tm_sec = Int32(clamping: components.second ?? 0)
            info.tmz_date.tm_min = Int32(clamping: components.minute ?? 0)
            info.tmz_date.tm_hour = Int32(clamping: components.hour ?? 0)
            info.tmz_date.tm_mday = Int32(clamping: components.day ?? 1)
            info.tmz_date.tm_mon = Int32(clamping: (components.month ?? 1) - 1)
            info.tmz_date.tm_year = Int32(clamping: components.year ?? 1980)
        }
        let status = zipOpenNewFileInZip3_64(handle, name, &info, nil, 0, nil, 0, nil, Z_DEFLATED, Z_DEFAULT_COMPRESSION, 0, -MAX_WBITS, DEF_MEM_LEVEL, Z_DEFAULT_STRATEGY, nil, 0, sizeHint >= 0xffff_ffff ? 1 : 0)
        if status != 0 {
            return false
        }
        self.entryIsOpen = true
        return true
    }

    /// Appends bytes to the open entry.
    @discardableResult
    public func write(_ buffer: UnsafeRawBufferPointer) -> Bool {
        guard let handle = self.handle, self.entryIsOpen else {
            return false
        }
        guard let base = buffer.baseAddress, buffer.count > 0 else {
            return true
        }
        var offset = 0
        let step = 1 << 20
        while offset < buffer.count {
            let count = min(step, buffer.count - offset)
            if zipWriteInFileInZip(handle, base + offset, UInt32(clamping: count)) != 0 {
                return false
            }
            offset += count
        }
        return true
    }

    @discardableResult
    public func write(_ data: Data) -> Bool {
        return data.withUnsafeBytes { buffer in
            return self.write(buffer)
        }
    }

    /// Ends the open entry. Returns false when minizip could not close it (the entry is then damaged).
    @discardableResult
    public func endEntry() -> Bool {
        guard let handle = self.handle, self.entryIsOpen else {
            return true
        }
        self.entryIsOpen = false
        return zipCloseFileInZip(handle) == 0
    }

    /// Writes the central directory and closes the file. Safe to call twice.
    @discardableResult
    public func close() -> Bool {
        guard let handle = self.handle else {
            return true
        }
        self.endEntry()
        self.handle = nil
        return zipClose(handle, nil) == 0
    }
}
