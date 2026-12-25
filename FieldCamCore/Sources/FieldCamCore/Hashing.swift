import Foundation

/// Standard CRC-32 (IEEE 802.3, reflected polynomial 0xEDB88320) used by ZIP entries.
public enum CRC32 {
    private static let table: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        return table
    }()

    /// Feeds a chunk into a running CRC. Start at 0xFFFFFFFF and finalize with `finalize`.
    static func update(_ crc: UInt32, data: Data) -> UInt32 {
        data.withUnsafeBytes { raw in
            var value = crc
            for byte in raw { value = updateByte(value, byte) }
            return value
        }
    }

    /// One unfinalized table step. ZipCrypto's key schedule uses this raw CRC step
    /// without the normal start/final XOR.
    static func updateByte(_ crc: UInt32, _ byte: UInt8) -> UInt32 {
        table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
    }

    static func finalize(_ crc: UInt32) -> UInt32 { crc ^ 0xFFFFFFFF }

    public static func checksum(_ data: Data) -> UInt32 {
        finalize(update(0xFFFFFFFF, data: data))
    }

    public static func hexChecksum(_ data: Data) -> String {
        String(format: "%08x", checksum(data))
    }

    /// Streams a file through CRC-32 without loading it into memory.
    public static func checksum(fileURL: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var crc: UInt32 = 0xFFFFFFFF
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            crc = update(crc, data: chunk)
        }
        return finalize(crc)
    }
}

/// Accumulates CRC-32 chunks; useful for streaming verification.
public struct CRC32Hasher {
    private var state: UInt32 = 0xFFFFFFFF

    public init() {}

    public mutating func update(_ data: Data) {
        state = CRC32.update(state, data: data)
    }

    public mutating func finalize() -> UInt32 {
        CRC32.finalize(state)
    }
}

// Dependency-free SHA-256 (FIPS 180-4). Works identically on iOS and in Windows/Linux tests.
private let sha256K: [UInt32] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
]

private let sha256InitialHash: [UInt32] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
]

private func rotateRight(_ value: UInt32, _ bits: UInt32) -> UInt32 {
    (value >> bits) | (value << (32 - bits))
}

private struct SHA256State {
    private var hash = sha256InitialHash
    private var buffer: [UInt8] = []
    private var totalBytes: UInt64 = 0

    mutating func update(_ data: Data) {
        totalBytes &+= UInt64(data.count)
        buffer.append(contentsOf: data)
        var offset = 0
        while buffer.count - offset >= 64 {
            compress(buffer, offset: offset)
            offset += 64
        }
        if offset > 0 {
            buffer.removeFirst(offset)
        }
    }

    mutating func finalize() -> [UInt8] {
        let bitLength = totalBytes &* 8
        buffer.append(0x80)
        while buffer.count % 64 != 56 { buffer.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            buffer.append(UInt8((bitLength >> UInt64(shift)) & 0xFF))
        }
        var offset = 0
        while offset < buffer.count {
            compress(buffer, offset: offset)
            offset += 64
        }

        var output = [UInt8]()
        output.reserveCapacity(32)
        for value in hash {
            output.append(UInt8((value >> 24) & 0xFF))
            output.append(UInt8((value >> 16) & 0xFF))
            output.append(UInt8((value >> 8) & 0xFF))
            output.append(UInt8(value & 0xFF))
        }
        return output
    }

    private mutating func compress(_ bytes: [UInt8], offset: Int) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            let j = offset + i * 4
            w[i] = (UInt32(bytes[j]) << 24) | (UInt32(bytes[j + 1]) << 16) | (UInt32(bytes[j + 2]) << 8) | UInt32(bytes[j + 3])
        }
        for i in 16..<64 {
            let s0 = rotateRight(w[i - 15], 7) ^ rotateRight(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = rotateRight(w[i - 2], 17) ^ rotateRight(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }

        var a = hash[0], b = hash[1], c = hash[2], d = hash[3]
        var e = hash[4], f = hash[5], g = hash[6], h = hash[7]
        for i in 0..<64 {
            let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
            let ch = (e & f) ^ (~e & g)
            let temp1 = h &+ s1 &+ ch &+ sha256K[i] &+ w[i]
            let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = s0 &+ maj
            h = g; g = f; f = e; e = d &+ temp1
            d = c; c = b; b = a; a = temp1 &+ temp2
        }
        hash[0] = hash[0] &+ a; hash[1] = hash[1] &+ b; hash[2] = hash[2] &+ c; hash[3] = hash[3] &+ d
        hash[4] = hash[4] &+ e; hash[5] = hash[5] &+ f; hash[6] = hash[6] &+ g; hash[7] = hash[7] &+ h
    }
}

/// Dependency-free SHA-256 (FIPS 180-4). Works identically on iOS and in Windows/Linux tests.
public enum SHA256 {
    public static func digest(_ data: Data) -> [UInt8] {
        var state = SHA256State()
        state.update(data)
        return state.finalize()
    }

    public static func hexDigest(_ data: Data) -> String {
        digest(data).map { String(format: "%02x", $0) }.joined()
    }

    public static func hexDigest(_ string: String) -> String {
        hexDigest(Data(string.utf8))
    }
}

/// Size, CRC-32 and SHA-256 for a file, computed in one streaming pass.
public struct FileDigest: Equatable, Sendable {
    public var byteSize: Int
    public var crc32: UInt32
    public var sha256: String

    public init(byteSize: Int, crc32: UInt32, sha256: String) {
        self.byteSize = byteSize
        self.crc32 = crc32
        self.sha256 = sha256
    }
}

public enum FileDigestReader {
    /// Streams a file to compute its size and ZIP CRC-32 only.
    public static func crc32(fileURL: URL, chunkSize: Int = 1_048_576) throws -> (byteSize: Int, crc32: UInt32) {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var state: UInt32 = 0xFFFFFFFF
        var size = 0
        while true {
            let chunk = try handle.read(upToCount: max(1, chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            size += chunk.count
            state = CRC32.update(state, data: chunk)
        }
        return (size, CRC32.finalize(state))
    }

    /// Reads a file once, computing its size, ZIP CRC-32 and SHA-256 with constant memory.
    public static func compute(fileURL: URL, chunkSize: Int = 1_048_576, progress: ((Double) -> Void)? = nil) throws -> FileDigest {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        let expectedSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
        var state = SHA256State()
        var crc: UInt32 = 0xFFFFFFFF
        var size = 0
        while true {
            let chunk = try handle.read(upToCount: max(1, chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            size += chunk.count
            state.update(chunk)
            crc = CRC32.update(crc, data: chunk)
            if expectedSize > 0 { progress?(min(1, Double(size) / Double(expectedSize))) }
        }
        let digest = state.finalize().map { String(format: "%02x", $0) }.joined()
        progress?(1)
        return FileDigest(byteSize: size, crc32: CRC32.finalize(crc), sha256: digest)
    }
}
