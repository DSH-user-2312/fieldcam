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

/// Reader for FieldCam capture archives (STORE and fixed-Huffman DEFLATE, no ZIP64/encryption).
/// It verifies CRC-32 and sizes on every read and protects extraction against path traversal.
public final class ZipArchiveReader {
    public let entries: [ZipReadEntry]
    private let data: Data
    private let bytes: [UInt8]

    public init(data: Data) throws {
        let rawBytes = [UInt8](data)
        self.data = data
        self.bytes = rawBytes
        self.entries = try ZipArchiveReader.parseCentralDirectory(rawBytes)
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

    public func data(for path: String) throws -> Data {
        guard let entry = entry(for: path) else { throw ZipReadError.memberNotFound(path) }
        if entry.flags & 0x0001 != 0 { throw ZipReadError.unsupported("encrypted entries are not supported") }
        guard entry.localHeaderOffset + 30 <= bytes.count, readU32(bytes, entry.localHeaderOffset) == 0x04034b50 else {
            throw ZipReadError.invalidArchive("bad local header for \(path)")
        }
        let nameLength = Int(readU16(bytes, entry.localHeaderOffset + 26))
        let extraLength = Int(readU16(bytes, entry.localHeaderOffset + 28))
        let payloadStart = entry.localHeaderOffset + 30 + nameLength + extraLength
        guard payloadStart + entry.compressedSize <= bytes.count else {
            throw ZipReadError.invalidArchive("truncated payload for \(path)")
        }
        let payload = Data(bytes[payloadStart..<(payloadStart + entry.compressedSize)])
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
            let content = try data(for: entry.path)
            try content.write(to: destination, options: .atomic)
            written.append(destination)
        }
        return written
    }

    // MARK: Parsing

    private static func findEndOfCentralDirectory(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowerBound = max(0, bytes.count - 22 - 65535)
        var index = bytes.count - 22
        while index >= lowerBound {
            if readU32(bytes, index) == 0x06054b50 {
                let commentLength = Int(readU16(bytes, index + 20))
                if index + 22 + commentLength <= bytes.count { return index }
            }
            index -= 1
        }
        return nil
    }

    private static func parseCentralDirectory(_ bytes: [UInt8]) throws -> [ZipReadEntry] {
        guard let eocd = findEndOfCentralDirectory(bytes) else {
            throw ZipReadError.invalidArchive("end-of-central-directory record not found")
        }
        let entryCount = Int(readU16(bytes, eocd + 10))
        let centralSize = Int(readU32(bytes, eocd + 12))
        var offset = Int(readU32(bytes, eocd + 16))
        guard offset >= 0, centralSize >= 0, offset + centralSize <= bytes.count else {
            throw ZipReadError.invalidArchive("central directory is out of bounds")
        }
        guard entryCount != 0xFFFF, offset != 0xFFFFFFFF else {
            throw ZipReadError.unsupported("ZIP64 archives are not supported")
        }

        var result: [ZipReadEntry] = []
        result.reserveCapacity(entryCount)
        for _ in 0..<entryCount {
            guard offset + 46 <= bytes.count, readU32(bytes, offset) == 0x02014b50 else {
                throw ZipReadError.invalidArchive("bad central directory header")
            }
            let flags = readU16(bytes, offset + 8)
            let method = readU16(bytes, offset + 10)
            let crc = readU32(bytes, offset + 16)
            let compressed = Int(readU32(bytes, offset + 20))
            let uncompressed = Int(readU32(bytes, offset + 24))
            let nameLength = Int(readU16(bytes, offset + 28))
            let extraLength = Int(readU16(bytes, offset + 30))
            let commentLength = Int(readU16(bytes, offset + 32))
            let localOffset = Int(readU32(bytes, offset + 42))
            let nameStart = offset + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd + extraLength + commentLength <= bytes.count else {
                throw ZipReadError.invalidArchive("truncated central directory entry")
            }
            let name = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self)
            result.append(ZipReadEntry(
                path: name,
                method: method,
                flags: flags,
                crc32: crc,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: localOffset
            ))
            offset = nameEnd + extraLength + commentLength
        }
        return result
    }
}

private func readU16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
    UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
}

private func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
}
