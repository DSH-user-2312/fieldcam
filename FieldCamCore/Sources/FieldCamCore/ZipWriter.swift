import Foundation

public enum ZipError: Error, LocalizedError {
    case invalidEntryPath(String)
    case duplicateEntry(String)
    case entryTooLarge(String)
    case archiveTooLarge
    case writerClosed

    public var errorDescription: String? {
        switch self {
        case .invalidEntryPath(let path): return "Invalid ZIP entry path: \(path)"
        case .duplicateEntry(let path): return "Duplicate ZIP entry: \(path)"
        case .entryTooLarge(let path): return "ZIP entry exceeds the 4 GiB limit: \(path)"
        case .archiveTooLarge: return "ZIP archive exceeds the 4 GiB limit."
        case .writerClosed: return "The ZIP writer has already been finished."
        }
    }
}

public enum ZipCompression: String, Sendable {
    /// Let FieldCam choose: media is stored, text/JSON/CSV is deflated (falling back to store if not smaller).
    case automatic
    case store
    case deflate
}

public enum ZipCompressionPolicy {
    private static let alreadyCompressedExtensions: Set<String> = [
        "mp4", "mov", "m4v", "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "zip", "gz", "m4a", "aac"
    ]

    public static func shouldStore(path: String, byteSize: Int) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        if alreadyCompressedExtensions.contains(ext) { return true }
        // Avoid burning CPU on very large opaque binaries.
        return byteSize > 24 * 1024 * 1024
    }
}

public struct ZipEntry: Sendable {
    public var path: String
    public var data: Data
    public var modificationDate: Date
    public var compression: ZipCompression

    public init(path: String, data: Data, modificationDate: Date = Date(), compression: ZipCompression = .automatic) {
        self.path = path
        self.data = data
        self.modificationDate = modificationDate
        self.compression = compression
    }
}

public struct ZipArchiveEntryInfo: Equatable, Sendable {
    public var path: String
    public var method: UInt16
    public var uncompressedSize: Int
    public var compressedSize: Int
    public var crc32: UInt32
    public var localHeaderOffset: UInt64
}

public struct ZipArchiveSummary: Equatable, Sendable {
    public var entries: [ZipArchiveEntryInfo]
    public var uncompressedBytes: Int
    public var compressedBytes: Int
    public var archiveBytes: Int

    public var entryCount: Int { entries.count }
}

/// Streaming ZIP (PKZIP 2.0, no ZIP64) writer with UTF-8 names, CRC-32 and raw DEFLATE entries.
public final class ZipArchiveWriter {
    private struct CentralRecord {
        var name: Data
        var method: UInt16
        var dosTime: UInt16
        var dosDate: UInt16
        var crc: UInt32
        var compressedSize: UInt32
        var uncompressedSize: UInt32
        var localHeaderOffset: UInt32
    }

    public let outputURL: URL
    private let handle: FileHandle
    private var offset: UInt64 = 0
    private var centralRecords: [CentralRecord] = []
    private var entryInfos: [ZipArchiveEntryInfo] = []
    private var seenPaths = Set<String>()
    private var totalUncompressed = 0
    private var totalCompressed = 0
    private var isFinished = false

    public init(outputURL: URL) throws {
        self.outputURL = outputURL
        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        guard FileManager.default.createFile(atPath: outputURL.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.handle = try FileHandle(forWritingTo: outputURL)
    }

    deinit {
        if !isFinished {
            try? handle.close()
        }
    }

    private static func normalizedPath(_ raw: String) throws -> String {
        let path = raw.replacingOccurrences(of: "\\", with: "/")
        // Reject absolute and empty paths rather than silently rewriting them.
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else {
            throw ZipError.invalidEntryPath(raw)
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) else {
            throw ZipError.invalidEntryPath(raw)
        }
        return path
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = min(max(c.year ?? 1980, 1980), 2107)
        let month = min(max(c.month ?? 1, 1), 12)
        let day = min(max(c.day ?? 1, 1), 31)
        let hour = min(max(c.hour ?? 0, 0), 23)
        let minute = min(max(c.minute ?? 0, 0), 59)
        let second = min(max(c.second ?? 0, 0), 59)
        let dosTime = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }

    private func append(_ data: Data) throws {
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
        guard offset <= UInt64(UInt32.max) else { throw ZipError.archiveTooLarge }
    }

    @discardableResult
    public func addEntry(
        path rawPath: String,
        data: Data,
        modificationDate: Date = Date(),
        compression: ZipCompression = .automatic
    ) throws -> ZipArchiveEntryInfo {
        guard !isFinished else { throw ZipError.writerClosed }
        let path = try Self.normalizedPath(rawPath)
        guard !seenPaths.contains(path) else { throw ZipError.duplicateEntry(path) }
        guard data.count <= Int(UInt32.max) else { throw ZipError.entryTooLarge(path) }
        seenPaths.insert(path)

        let nameData = Data(path.utf8)
        guard nameData.count <= Int(UInt16.max) else { throw ZipError.invalidEntryPath(rawPath) }

        var method: UInt16
        var payload: Data
        let useDeflate: Bool
        switch compression {
        case .store:
            useDeflate = false
        case .deflate:
            useDeflate = true
        case .automatic:
            useDeflate = !ZipCompressionPolicy.shouldStore(path: path, byteSize: data.count)
        }

        if useDeflate {
            let compressed = try Deflate.compress(data)
            if compressed.count < data.count {
                method = 8
                payload = compressed
            } else {
                method = 0
                payload = data
            }
        } else {
            method = 0
            payload = data
        }

        let crc = CRC32.checksum(data)
        let dos = Self.dosDateTime(modificationDate)
        let localOffset = offset

        var localHeader = Data()
        localHeader.appendUInt32(0x04034b50)
        localHeader.appendUInt16(20)          // version needed to extract
        localHeader.appendUInt16(0x0800)      // UTF-8 file name flag
        localHeader.appendUInt16(method)
        localHeader.appendUInt16(dos.time)
        localHeader.appendUInt16(dos.date)
        localHeader.appendUInt32(crc)
        localHeader.appendUInt32(UInt32(payload.count))
        localHeader.appendUInt32(UInt32(data.count))
        localHeader.appendUInt16(UInt16(nameData.count))
        localHeader.appendUInt16(0)           // extra field length
        localHeader.append(nameData)

        try append(localHeader)
        if !payload.isEmpty {
            try append(payload)
        }

        let record = CentralRecord(
            name: nameData,
            method: method,
            dosTime: dos.time,
            dosDate: dos.date,
            crc: crc,
            compressedSize: UInt32(payload.count),
            uncompressedSize: UInt32(data.count),
            localHeaderOffset: UInt32(localOffset)
        )
        centralRecords.append(record)

        let info = ZipArchiveEntryInfo(
            path: path,
            method: method,
            uncompressedSize: data.count,
            compressedSize: payload.count,
            crc32: crc,
            localHeaderOffset: localOffset
        )
        entryInfos.append(info)
        totalUncompressed += data.count
        totalCompressed += payload.count
        return info
    }

    public func finish() throws -> ZipArchiveSummary {
        guard !isFinished else { throw ZipError.writerClosed }
        let centralDirectoryOffset = offset
        guard centralRecords.count <= Int(UInt16.max) else { throw ZipError.archiveTooLarge }

        var central = Data()
        for record in centralRecords {
            central.appendUInt32(0x02014b50)
            central.appendUInt16(0x031E)      // version made by: UNIX, ZIP 3.0
            central.appendUInt16(20)          // version needed
            central.appendUInt16(0x0800)      // UTF-8
            central.appendUInt16(record.method)
            central.appendUInt16(record.dosTime)
            central.appendUInt16(record.dosDate)
            central.appendUInt32(record.crc)
            central.appendUInt32(record.compressedSize)
            central.appendUInt32(record.uncompressedSize)
            central.appendUInt16(UInt16(record.name.count))
            central.appendUInt16(0)           // extra length
            central.appendUInt16(0)           // comment length
            central.appendUInt16(0)           // disk number start
            central.appendUInt16(0)           // internal attributes
            central.appendUInt32(0x81A40000)  // external attributes: regular file 0644
            central.appendUInt32(record.localHeaderOffset)
            central.append(record.name)
        }
        guard central.count <= Int(UInt32.max), centralDirectoryOffset <= UInt64(UInt32.max) else {
            throw ZipError.archiveTooLarge
        }

        var end = Data()
        end.appendUInt32(0x06054b50)
        end.appendUInt16(0)                   // number of this disk
        end.appendUInt16(0)                   // disk with central directory
        end.appendUInt16(UInt16(centralRecords.count))
        end.appendUInt16(UInt16(centralRecords.count))
        end.appendUInt32(UInt32(central.count))
        end.appendUInt32(UInt32(centralDirectoryOffset))
        end.appendUInt16(0)                   // comment length

        if !central.isEmpty { try append(central) }
        if !end.isEmpty { try append(end) }

        try handle.synchronize()
        try handle.close()
        isFinished = true

        return ZipArchiveSummary(
            entries: entryInfos,
            uncompressedBytes: totalUncompressed,
            compressedBytes: totalCompressed,
            archiveBytes: Int(offset)
        )
    }

    /// Convenience for tests and small in-memory archives.
    public static func archiveData(entries: [ZipEntry], modificationDate: Date = Date()) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fieldcam-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try ZipArchiveWriter(outputURL: url)
        for entry in entries {
            try writer.addEntry(path: entry.path, data: entry.data, modificationDate: entry.modificationDate, compression: entry.compression)
        }
        _ = try writer.finish()
        return try Data(contentsOf: url)
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
