import Foundation

public enum ZipError: Error, LocalizedError {
    case invalidEntryPath(String)
    case duplicateEntry(String)
    case entryTooLarge(String)
    case archiveTooLarge
    case writerClosed
    case fileChanged(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEntryPath(let path): return "Invalid ZIP entry path: \(path)"
        case .duplicateEntry(let path): return "Duplicate ZIP entry: \(path)"
        case .entryTooLarge(let path): return "ZIP entry is too large: \(path)"
        case .archiveTooLarge: return "ZIP archive exceeds the supported size limit."
        case .writerClosed: return "The ZIP writer has already been finished."
        case .fileChanged(let path): return "The source file changed while it was being archived: \(path)"
        }
    }
}

public enum ZipCompression: String, Sendable {
    /// Let FieldCam choose: media is stored, text/JSON/CSV is deflated (falling back to store if not smaller or if large).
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
        // Avoid burning CPU or RAM on very large opaque files.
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

/// Streaming ZIP (PKZIP 2.0 with ZIP64 for >4 GiB entries/archives), UTF-8 names, CRC-32 and raw DEFLATE entries.
/// Media and other large files can be added from disk and are copied in chunks without loading them into memory.
public final class ZipArchiveWriter {
    private struct CentralRecord {
        var name: Data
        var method: UInt16
        var flags: UInt16
        var dosTime: UInt16
        var dosDate: UInt16
        var crc: UInt32
        var compressedSize: UInt64
        var uncompressedSize: UInt64
        var localHeaderOffset: UInt64
    }

    public let outputURL: URL
    private let handle: FileHandle
    private let password: Data?
    private var offset: UInt64 = 0
    private var centralRecords: [CentralRecord] = []
    private var entryInfos: [ZipArchiveEntryInfo] = []
    private var seenPaths = Set<String>()
    private var totalUncompressed: UInt64 = 0
    private var totalCompressed: UInt64 = 0
    private var isFinished = false
    /// Internal test hook: emit ZIP64 headers even for small entries so ZIP64 parsing can be exercised cheaply.
    private let forceZip64: Bool

    public convenience init(outputURL: URL, password: String? = nil) throws {
        try self.init(outputURL: outputURL, forceZip64: false, password: password)
    }

    init(outputURL: URL, forceZip64: Bool, password: String? = nil) throws {
        self.forceZip64 = forceZip64
        self.password = (password?.isEmpty == false) ? Data(password!.utf8) : nil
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
        guard offset <= UInt64.max - UInt64(data.count) else { throw ZipError.archiveTooLarge }
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
    }

    private func validatedNewEntry(_ rawPath: String) throws -> (path: String, nameData: Data) {
        guard !isFinished else { throw ZipError.writerClosed }
        let path = try Self.normalizedPath(rawPath)
        guard !seenPaths.contains(path) else { throw ZipError.duplicateEntry(path) }
        let nameData = Data(path.utf8)
        guard nameData.count <= Int(UInt16.max) else { throw ZipError.invalidEntryPath(rawPath) }
        return (path, nameData)
    }

    private func writeLocalHeader(
        nameData: Data,
        method: UInt16,
        flags: UInt16,
        dosTime: UInt16,
        dosDate: UInt16,
        crc: UInt32,
        compressedSize: UInt64,
        uncompressedSize: UInt64
    ) throws {
        let needsZip64 = forceZip64 || compressedSize > UInt64(UInt32.max) || uncompressedSize > UInt64(UInt32.max)
        var header = Data()
        header.appendUInt32(0x04034b50)
        header.appendUInt16(needsZip64 ? 45 : 20)
        header.appendUInt16(flags)      // UTF-8 name + optional ZipCrypto encryption
        header.appendUInt16(method)
        header.appendUInt16(dosTime)
        header.appendUInt16(dosDate)
        header.appendUInt32(crc)
        header.appendUInt32(needsZip64 ? UInt32.max : UInt32(compressedSize))
        header.appendUInt32(needsZip64 ? UInt32.max : UInt32(uncompressedSize))
        header.appendUInt16(UInt16(nameData.count))
        header.appendUInt16(needsZip64 ? 20 : 0) // extra field length
        header.append(nameData)
        if needsZip64 {
            header.appendUInt16(0x0001)
            header.appendUInt16(16)
            header.appendUInt64(uncompressedSize)
            header.appendUInt64(compressedSize)
        }
        try append(header)
    }

    private func recordEntry(
        path: String,
        nameData: Data,
        method: UInt16,
        flags: UInt16,
        dosTime: UInt16,
        dosDate: UInt16,
        crc: UInt32,
        compressedSize: UInt64,
        uncompressedSize: UInt64,
        localHeaderOffset: UInt64
    ) {
        centralRecords.append(CentralRecord(
            name: nameData,
            method: method,
            flags: flags,
            dosTime: dosTime,
            dosDate: dosDate,
            crc: crc,
            compressedSize: compressedSize,
            uncompressedSize: uncompressedSize,
            localHeaderOffset: localHeaderOffset
        ))
        entryInfos.append(ZipArchiveEntryInfo(
            path: path,
            method: method,
            uncompressedSize: Int(uncompressedSize),
            compressedSize: Int(compressedSize),
            crc32: crc,
            localHeaderOffset: localHeaderOffset
        ))
        totalUncompressed += uncompressedSize
        totalCompressed += compressedSize
    }

    private func addDataEntry(
        path: String,
        nameData: Data,
        data: Data,
        modificationDate: Date,
        compression: ZipCompression
    ) throws -> ZipArchiveEntryInfo {
        let dos = Self.dosDateTime(modificationDate)
        let useDeflate: Bool
        switch compression {
        case .store: useDeflate = false
        case .deflate: useDeflate = true
        case .automatic: useDeflate = !ZipCompressionPolicy.shouldStore(path: path, byteSize: data.count)
        }

        var method: UInt16 = 0
        var payload = data
        if useDeflate {
            let compressed = try Deflate.compress(data)
            if compressed.count < data.count {
                method = 8
                payload = compressed
            }
        }

        let crc = CRC32.checksum(data)
        let localOffset = offset
        let uncompressedSize = UInt64(data.count)
        var flags: UInt16 = 0x0800
        if let password {
            let crypto = ZipCrypto(password: password, crc: crc)
            var encrypted = crypto.encryptHeader()
            encrypted.append(crypto.encrypt(payload))
            payload = encrypted
            flags |= 0x0001
        }
        let compressedSize = UInt64(payload.count)
        try writeLocalHeader(
            nameData: nameData, method: method, flags: flags, dosTime: dos.time, dosDate: dos.date, crc: crc,
            compressedSize: compressedSize, uncompressedSize: uncompressedSize
        )
        if !payload.isEmpty { try append(payload) }
        recordEntry(
            path: path, nameData: nameData, method: method, flags: flags, dosTime: dos.time, dosDate: dos.date, crc: crc,
            compressedSize: compressedSize, uncompressedSize: uncompressedSize, localHeaderOffset: localOffset
        )
        return entryInfos[entryInfos.count - 1]
    }

    @discardableResult
    public func addEntry(
        path rawPath: String,
        data: Data,
        modificationDate: Date = Date(),
        compression: ZipCompression = .automatic
    ) throws -> ZipArchiveEntryInfo {
        let validated = try validatedNewEntry(rawPath)
        seenPaths.insert(validated.path)
        return try addDataEntry(
            path: validated.path, nameData: validated.nameData, data: data,
            modificationDate: modificationDate, compression: compression
        )
    }

    /// Adds a file by streaming it into the archive. Large entries are copied in fixed-size chunks.
    /// Pass `digest` when the caller already computed it to avoid another full read.
    @discardableResult
    public func addEntry(
        path rawPath: String,
        fileURL: URL,
        modificationDate: Date = Date(),
        compression: ZipCompression = .automatic,
        digest: FileDigest? = nil,
        progress: ((Int) -> Void)? = nil
    ) throws -> ZipArchiveEntryInfo {
        let validated = try validatedNewEntry(rawPath)
        let fm = FileManager.default
        let attributes = try fm.attributesOfItem(atPath: fileURL.path)
        guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
            throw ZipError.invalidEntryPath(rawPath)
        }
        let byteSize = (attributes[.size] as? NSNumber)?.intValue ?? 0

        let useStreamingStore: Bool
        switch compression {
        case .store: useStreamingStore = true
        case .deflate: useStreamingStore = false
        case .automatic: useStreamingStore = ZipCompressionPolicy.shouldStore(path: validated.path, byteSize: byteSize)
        }

        if !useStreamingStore {
            // Small text entries still benefit from the in-memory deflater.
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            seenPaths.insert(validated.path)
            return try addDataEntry(
                path: validated.path, nameData: validated.nameData, data: data,
                modificationDate: modificationDate, compression: compression
            )
        }

        let expected: FileDigest
        if let digest = digest {
            expected = digest
        } else {
            let stream = try FileDigestReader.crc32(fileURL: fileURL)
            expected = FileDigest(byteSize: stream.byteSize, crc32: stream.crc32, sha256: "")
        }
        guard expected.byteSize == byteSize else {
            throw ZipError.fileChanged(validated.path)
        }

        seenPaths.insert(validated.path)
        let dos = Self.dosDateTime(modificationDate)
        let localOffset = offset
        let size = UInt64(expected.byteSize)
        var flags: UInt16 = 0x0800
        var crypto: ZipCrypto?
        var storedSize = size
        if let password {
            flags |= 0x0001
            crypto = ZipCrypto(password: password, crc: expected.crc32)
            storedSize = size + 12
        }
        try writeLocalHeader(
            nameData: validated.nameData, method: 0, flags: flags, dosTime: dos.time, dosDate: dos.date, crc: expected.crc32,
            compressedSize: storedSize, uncompressedSize: size
        )
        if let crypto { try append(crypto.encryptHeader()) }

        let source: FileHandle
        do {
            source = try FileHandle(forReadingFrom: fileURL)
        } catch {
            throw error
        }
        defer { try? source.close() }
        var consumed = 0
        var crc = CRC32Hasher()
        while true {
            let chunk = try source.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            consumed += chunk.count
            guard consumed <= expected.byteSize else { throw ZipError.fileChanged(validated.path) }
            crc.update(chunk)
            try append(crypto?.encrypt(chunk) ?? chunk)
            progress?(consumed)
        }
        guard consumed == expected.byteSize, crc.finalize() == expected.crc32 else {
            throw ZipError.fileChanged(validated.path)
        }

        recordEntry(
            path: validated.path, nameData: validated.nameData, method: 0, flags: flags, dosTime: dos.time, dosDate: dos.date,
            crc: expected.crc32, compressedSize: storedSize, uncompressedSize: size, localHeaderOffset: localOffset
        )
        return entryInfos[entryInfos.count - 1]
    }

    private func centralRecordData(_ record: CentralRecord) -> Data {
        let sizeZip64 = forceZip64 || record.compressedSize > UInt64(UInt32.max) || record.uncompressedSize > UInt64(UInt32.max)
        let offsetZip64 = forceZip64 || record.localHeaderOffset > UInt64(UInt32.max)
        let zip64 = sizeZip64 || offsetZip64
        var data = Data()
        data.appendUInt32(0x02014b50)
        data.appendUInt16(zip64 ? 0x032D : 0x031E) // version made by: UNIX, ZIP 3.0 or 4.5
        data.appendUInt16(zip64 ? 45 : 20)         // version needed
        data.appendUInt16(record.flags)             // UTF-8 name + optional ZipCrypto encryption
        data.appendUInt16(record.method)
        data.appendUInt16(record.dosTime)
        data.appendUInt16(record.dosDate)
        data.appendUInt32(record.crc)
        data.appendUInt32(sizeZip64 ? UInt32.max : UInt32(record.compressedSize))
        data.appendUInt32(sizeZip64 ? UInt32.max : UInt32(record.uncompressedSize))
        data.appendUInt16(UInt16(record.name.count))
        var extra = Data()
        if sizeZip64 {
            extra.appendUInt64(record.uncompressedSize)
            extra.appendUInt64(record.compressedSize)
        }
        if offsetZip64 {
            extra.appendUInt64(record.localHeaderOffset)
        }
        data.appendUInt16(extra.isEmpty ? 0 : UInt16(extra.count + 4))
        data.appendUInt16(0)           // comment length
        data.appendUInt16(0)           // disk number start
        data.appendUInt16(0)           // internal attributes
        data.appendUInt32(0x81A40000)  // external attributes: regular file 0644
        data.appendUInt32(offsetZip64 ? UInt32.max : UInt32(record.localHeaderOffset))
        data.append(record.name)
        if !extra.isEmpty {
            data.appendUInt16(0x0001)
            data.appendUInt16(UInt16(extra.count))
            data.append(extra)
        }
        return data
    }

    public func finish() throws -> ZipArchiveSummary {
        guard !isFinished else { throw ZipError.writerClosed }
        let centralDirectoryOffset = offset

        var central = Data()
        for record in centralRecords {
            central.append(centralRecordData(record))
        }
        let centralSize = UInt64(central.count)
        let anyEntryZip64 = centralRecords.contains {
            $0.compressedSize > UInt64(UInt32.max) || $0.uncompressedSize > UInt64(UInt32.max) || $0.localHeaderOffset > UInt64(UInt32.max)
        }
        let needsZip64 = forceZip64 || anyEntryZip64 || UInt64(centralRecords.count) > UInt64(UInt16.max) ||
            centralDirectoryOffset > UInt64(UInt32.max) || centralSize > UInt64(UInt32.max) ||
            centralDirectoryOffset + centralSize > UInt64(UInt32.max)

        if !central.isEmpty { try append(central) }

        if needsZip64 {
            let zip64Offset = offset
            var zip64 = Data()
            zip64.appendUInt32(0x06064b50)
            zip64.appendUInt64(44) // size of remaining fixed ZIP64 EOCD record
            zip64.appendUInt16(45)
            zip64.appendUInt16(45)
            zip64.appendUInt32(0)
            zip64.appendUInt32(0)
            zip64.appendUInt64(UInt64(centralRecords.count))
            zip64.appendUInt64(UInt64(centralRecords.count))
            zip64.appendUInt64(centralSize)
            zip64.appendUInt64(centralDirectoryOffset)
            try append(zip64)

            var locator = Data()
            locator.appendUInt32(0x07064b50)
            locator.appendUInt32(0)
            locator.appendUInt64(zip64Offset)
            locator.appendUInt32(1)
            try append(locator)
        }

        var end = Data()
        end.appendUInt32(0x06054b50)
        end.appendUInt16(0)
        end.appendUInt16(0)
        if needsZip64 {
            end.appendUInt16(UInt16.max)
            end.appendUInt16(UInt16.max)
            end.appendUInt32(UInt32.max)
            end.appendUInt32(UInt32.max)
        } else {
            end.appendUInt16(UInt16(centralRecords.count))
            end.appendUInt16(UInt16(centralRecords.count))
            end.appendUInt32(UInt32(centralSize))
            end.appendUInt32(UInt32(centralDirectoryOffset))
        }
        end.appendUInt16(0)
        try append(end)

        guard offset <= UInt64(Int.max) else { throw ZipError.archiveTooLarge }
        try handle.synchronize()
        try handle.close()
        isFinished = true

        return ZipArchiveSummary(
            entries: entryInfos,
            uncompressedBytes: Int(totalUncompressed),
            compressedBytes: Int(totalCompressed),
            archiveBytes: Int(offset)
        )
    }

    /// Convenience for tests and small in-memory archives.
    public static func archiveData(entries: [ZipEntry], modificationDate: Date = Date()) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fieldcam-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try ZipArchiveWriter(outputURL: url)
        for entry in entries {
            try writer.addEntry(path: entry.path, data: entry.data, modificationDate: modificationDate, compression: entry.compression)
        }
        _ = try writer.finish()
        return try Data(contentsOf: url)
    }
}


/// Traditional PKWARE ZipCrypto stream (general-purpose flag bit 0). This is the legacy
/// password scheme understood by common ZIP tools; it is not strong modern encryption.
private final class ZipCrypto {
    private var key0: UInt32 = 0x12345678
    private var key1: UInt32 = 0x23456789
    private var key2: UInt32 = 0x34567890
    private let headerPlaintext: Data

    init(password: Data, crc: UInt32) {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 12)
        for index in 0..<11 {
            bytes[index] = UInt8.random(in: UInt8.min...UInt8.max, using: &generator)
        }
        bytes[11] = UInt8(truncatingIfNeeded: crc >> 24)
        headerPlaintext = Data(bytes)
        for byte in password { update(byte) }
    }

    func encryptHeader() -> Data { encrypt(headerPlaintext) }

    func encrypt(_ data: Data) -> Data {
        var output = Data(count: data.count)
        var index = 0
        for byte in data {
            output[index] = byte ^ streamByte
            index += 1
            update(byte)
        }
        return output
    }

    private var streamByte: UInt8 {
        let temp = key2 | 2
        return UInt8(truncatingIfNeeded: (temp &* (temp ^ 1)) >> 8)
    }

    private func update(_ byte: UInt8) {
        key0 = CRC32.updateByte(key0, byte)
        key1 = (key1 &+ (key0 & 0xFF)) &* 134_775_813 &+ 1
        key2 = CRC32.updateByte(key2, UInt8(truncatingIfNeeded: key1 >> 24))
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

    mutating func appendUInt64(_ value: UInt64) {
        for shift in stride(from: 0, through: 56, by: 8) {
            append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
    }
}
