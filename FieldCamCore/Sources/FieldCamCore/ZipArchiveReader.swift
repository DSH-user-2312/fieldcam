import Foundation

public enum ZipReadError: Error, LocalizedError {
    case invalidArchive(String)
    case memberNotFound(String)
    case unsupported(String)
    case corruptMember(String)
    case unsafePath(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): return "Invalid ZIP archive: \(detail)"
        case .memberNotFound(let path): return "ZIP member not found: \(path)"
        case .unsupported(let detail): return "Unsupported ZIP feature: \(detail)"
        case .corruptMember(let path): return "ZIP member failed integrity checks: \(path)"
        case .unsafePath(let path): return "Unsafe ZIP path: \(path)"
        }
    }
}

public struct ZipReadEntry: Equatable, Sendable {
    public var path: String
    public var method: UInt16
    public var flags: UInt16
    public var crc32: UInt32
    public var compressedSize: Int
    public var uncompressedSize: Int
    public var localHeaderOffset: Int
}

/// Reader for FieldCam capture archives (STORE and fixed-Huffman DEFLATE, classic ZIP and ZIP64).
/// It verifies CRC-32 and sizes on every read, protects extraction against path traversal, and streams
/// stored entries such as long videos directly to disk without loading them into memory.
public final class ZipArchiveReader {
    public let entries: [ZipReadEntry]
    private let data: Data

    public init(data: Data) throws {
        self.data = data
        self.entries = try ZipArchiveReader.parseCentralDirectory(data)
    }

    public convenience init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(data: data)
    }

    public var paths: [String] { entries.map { $0.path } }

    public func contains(_ path: String) -> Bool {
        entries.contains { $0.path == path }
    }

    public func entry(for path: String) -> ZipReadEntry? {
        entries.first { $0.path == path }
    }

    /// Returns a small member as Data. For large stored members prefer `extractAll(to:)`, which streams.
    public func data(for path: String) throws -> Data {
        guard let entry = entry(for: path) else { throw ZipReadError.memberNotFound(path) }
        let range = try payloadRange(for: entry)
        let payload = data.subdata(in: range)
        let output: Data
        switch entry.method {
        case 0:
            guard entry.compressedSize == entry.uncompressedSize else { throw ZipReadError.corruptMember(path) }
            output = payload
        case 8:
            output = try Inflate.decompress(payload, expectedSize: entry.uncompressedSize)
        default:
            throw ZipReadError.unsupported("compression method \(entry.method) for \(path)")
        }
        guard output.count == entry.uncompressedSize, CRC32.checksum(output) == entry.crc32 else {
            throw ZipReadError.corruptMember(path)
        }
        return output
    }

    /// Extracts every file entry into `directory`, guarding against absolute paths and ".." traversal.
    /// Stored entries (such as recorded video) are copied in chunks and are never held in memory as a whole.
    @discardableResult
    public func extractAll(to directory: URL) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let rootPath = directory.standardizedFileURL.path
        var written: [URL] = []

        for entry in entries {
            if entry.path.hasSuffix("/") { continue }
            if entry.path.hasPrefix("__MACOSX/") { continue }
            let components = entry.path.split(separator: "/").map(String.init)
            guard !entry.path.hasPrefix("/"), !components.contains(".."), !components.contains(""), !entry.path.contains("\\") else {
                throw ZipReadError.unsafePath(entry.path)
            }
            let destination = directory.appendingPathComponent(entry.path)
            let parent = destination.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            // Ensure the resolved destination stays inside the extraction root.
            let resolvedParent = parent.standardizedFileURL.path
            guard resolvedParent == rootPath || resolvedParent.hasPrefix(rootPath + "/") else {
                throw ZipReadError.unsafePath(entry.path)
            }

            if entry.method == 0 {
                try streamStoredEntry(entry, to: destination)
            } else {
                let content = try data(for: entry.path)
                try content.write(to: destination, options: .atomic)
            }
            written.append(destination)
        }
        return written
    }

    private func streamStoredEntry(_ entry: ZipReadEntry, to destination: URL) throws {
        guard entry.compressedSize == entry.uncompressedSize else { throw ZipReadError.corruptMember(entry.path) }
        let range = try payloadRange(for: entry)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        guard fm.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: destination)
        do {
            var crc = CRC32Hasher()
            var cursor = range.lowerBound
            while cursor < range.upperBound {
                let count = min(1_048_576, range.upperBound - cursor)
                let chunk = data.subdata(in: cursor..<(cursor + count))
                crc.update(chunk)
                try output.write(contentsOf: chunk)
                cursor += count
            }
            try output.close()
            guard crc.finalize() == entry.crc32 else {
                try? fm.removeItem(at: destination)
                throw ZipReadError.corruptMember(entry.path)
            }
        } catch {
            try? output.close()
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    private func payloadRange(for entry: ZipReadEntry) throws -> Range<Int> {
        if entry.flags & 0x0001 != 0 { throw ZipReadError.unsupported("encrypted entries are not supported") }
        let local = entry.localHeaderOffset
        guard local >= 0, local + 30 <= data.count, readU32(data, local) == 0x04034b50 else {
            throw ZipReadError.invalidArchive("bad local header for \(entry.path)")
        }
        let nameLength = Int(readU16(data, local + 26))
        let extraLength = Int(readU16(data, local + 28))
        let payloadStart = local + 30 + nameLength + extraLength
        guard entry.compressedSize >= 0, payloadStart >= 0, payloadStart <= data.count, entry.compressedSize <= data.count - payloadStart else {
            throw ZipReadError.invalidArchive("truncated payload for \(entry.path)")
        }
        // Only STORE and fixed-Huffman DEFLATE are supported, matching the writer.
        guard entry.method == 0 || entry.method == 8 else {
            throw ZipReadError.unsupported("compression method \(entry.method) for \(entry.path)")
        }
        return payloadStart..<(payloadStart + entry.compressedSize)
    }

    // MARK: Parsing

    private static func findEndOfCentralDirectory(_ data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let lowerBound = max(0, data.count - 22 - 65535)
        var index = data.count - 22
        while index >= lowerBound {
            if readU32(data, index) == 0x06054b50 {
                let commentLength = Int(readU16(data, index + 20))
                if index + 22 + commentLength <= data.count { return index }
            }
            index -= 1
        }
        return nil
    }

    private static func parseCentralDirectory(_ data: Data) throws -> [ZipReadEntry] {
        guard let eocd = findEndOfCentralDirectory(data) else {
            throw ZipReadError.invalidArchive("end-of-central-directory record not found")
        }
        var entryCount = UInt64(readU16(data, eocd + 10))
        var centralSize = UInt64(readU32(data, eocd + 12))
        var centralOffset = UInt64(readU32(data, eocd + 16))

        let locatorOffset = eocd - 20
        let hasZip64Locator = locatorOffset >= 0 && readU32(data, locatorOffset) == 0x07064b50
        if hasZip64Locator {
            let zip64Offset64 = readU64(data, locatorOffset + 8)
            guard zip64Offset64 <= UInt64(Int.max) else {
                throw ZipReadError.invalidArchive("ZIP64 central directory offset is out of range")
            }
            let zip64Offset = Int(zip64Offset64)
            guard zip64Offset >= 0, zip64Offset + 56 <= data.count, readU32(data, zip64Offset) == 0x06064b50 else {
                throw ZipReadError.invalidArchive("bad ZIP64 end-of-central-directory record")
            }
            entryCount = readU64(data, zip64Offset + 32)
            centralSize = readU64(data, zip64Offset + 40)
            centralOffset = readU64(data, zip64Offset + 48)
        } else if entryCount == 0xFFFF || centralSize == 0xFFFFFFFF || centralOffset == 0xFFFFFFFF {
            throw ZipReadError.invalidArchive("ZIP64 sentinel values found without a ZIP64 locator")
        }

        guard centralOffset <= UInt64(Int.max), centralSize <= UInt64(Int.max), entryCount <= UInt64(Int.max) else {
            throw ZipReadError.invalidArchive("central directory values are out of range")
        }
        let offset = Int(centralOffset)
        let size = Int(centralSize)
        let count = Int(entryCount)
        guard offset >= 0, size >= 0, offset <= data.count, size <= data.count - offset else {
            throw ZipReadError.invalidArchive("central directory is out of bounds")
        }

        var result: [ZipReadEntry] = []
        result.reserveCapacity(min(count, 4096))
        var cursor = offset
        for _ in 0..<count {
            guard cursor >= 0, cursor + 46 <= data.count, readU32(data, cursor) == 0x02014b50 else {
                throw ZipReadError.invalidArchive("bad central directory header")
            }
            let flags = readU16(data, cursor + 8)
            let method = readU16(data, cursor + 10)
            let crc = readU32(data, cursor + 16)
            var compressed = UInt64(readU32(data, cursor + 20))
            var uncompressed = UInt64(readU32(data, cursor + 24))
            let nameLength = Int(readU16(data, cursor + 28))
            let extraLength = Int(readU16(data, cursor + 30))
            let commentLength = Int(readU16(data, cursor + 32))
            var localOffset = UInt64(readU32(data, cursor + 42))
            let diskStart = readU16(data, cursor + 34)
            let nameStart = cursor + 46
            let extraStart = nameStart + nameLength
            let commentStart = extraStart + extraLength
            let next = commentStart + commentLength
            guard next <= data.count, nameStart >= 0, extraStart <= data.count, commentStart <= data.count else {
                throw ZipReadError.invalidArchive("truncated central directory entry")
            }
            let name = String(decoding: data[nameStart..<extraStart], as: UTF8.self)

            if uncompressed == 0xFFFFFFFF || compressed == 0xFFFFFFFF || localOffset == 0xFFFFFFFF || diskStart == 0xFFFF {
                var p = extraStart
                let extraEnd = commentStart
                var resolved = false
                while p + 4 <= extraEnd {
                    let fieldID = readU16(data, p)
                    let fieldSize = Int(readU16(data, p + 2))
                    let fieldStart = p + 4
                    let fieldEnd = fieldStart + fieldSize
                    guard fieldEnd <= extraEnd else {
                        throw ZipReadError.invalidArchive("truncated extra field in \(name)")
                    }
                    if fieldID == 0x0001 {
                        var q = fieldStart
                        if uncompressed == 0xFFFFFFFF {
                            guard q + 8 <= fieldEnd else { throw ZipReadError.invalidArchive("short ZIP64 extra field in \(name)") }
                            uncompressed = readU64(data, q); q += 8
                        }
                        if compressed == 0xFFFFFFFF {
                            guard q + 8 <= fieldEnd else { throw ZipReadError.invalidArchive("short ZIP64 extra field in \(name)") }
                            compressed = readU64(data, q); q += 8
                        }
                        if localOffset == 0xFFFFFFFF {
                            guard q + 8 <= fieldEnd else { throw ZipReadError.invalidArchive("short ZIP64 extra field in \(name)") }
                            localOffset = readU64(data, q); q += 8
                        }
                        if diskStart == 0xFFFF {
                            guard q + 4 <= fieldEnd else { throw ZipReadError.invalidArchive("short ZIP64 extra field in \(name)") }
                            q += 4
                        }
                        resolved = true
                        break
                    }
                    p = fieldEnd
                }
                guard resolved else { throw ZipReadError.invalidArchive("missing ZIP64 extra field in \(name)") }
            }

            guard compressed <= UInt64(Int.max), uncompressed <= UInt64(Int.max), localOffset <= UInt64(Int.max) else {
                throw ZipReadError.invalidArchive("entry size or offset is out of range")
            }
            result.append(ZipReadEntry(
                path: name,
                method: method,
                flags: flags,
                crc32: crc,
                compressedSize: Int(compressed),
                uncompressedSize: Int(uncompressed),
                localHeaderOffset: Int(localOffset)
            ))
            cursor = next
        }
        return result
    }
}

private func readU16(_ data: Data, _ offset: Int) -> UInt16 {
    let base = data.startIndex + offset
    return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
}

private func readU32(_ data: Data, _ offset: Int) -> UInt32 {
    let base = data.startIndex + offset
    return UInt32(data[base]) | (UInt32(data[base + 1]) << 8) | (UInt32(data[base + 2]) << 16) | (UInt32(data[base + 3]) << 24)
}

private func readU64(_ data: Data, _ offset: Int) -> UInt64 {
    let base = data.startIndex + offset
    var value: UInt64 = 0
    for i in 0..<8 {
        value |= UInt64(data[base + i]) << UInt64(i * 8)
    }
    return value
}
