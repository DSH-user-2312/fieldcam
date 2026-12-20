import Foundation

public enum DeflateError: Error, LocalizedError {
    case inputTooLarge

    public var errorDescription: String? {
        switch self {
        case .inputTooLarge: return "Input is too large for the built-in deflate encoder."
        }
    }
}

/// A small, dependency-free DEFLATE (RFC 1951) encoder using one fixed-Huffman block and LZ77 matching.
/// It produces standard raw deflate streams accepted by zlib, Info-ZIP, macOS Archive Utility and Windows Explorer.
public enum Deflate {
    private static let windowSize = 32768
    private static let windowMask = 32767
    private static let hashSize = 32768
    private static let minMatch = 3
    private static let maxMatch = 258
    private static let maxChain = 48

    private static let lengthBase: [Int] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
        67, 83, 99, 115, 131, 163, 195, 227, 258
    ]
    private static let lengthExtra: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3,
        4, 4, 4, 4, 5, 5, 5, 5, 0
    ]
    private static let distanceBase: [Int] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
        1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    ]
    private static let distanceExtra: [Int] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8,
        9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ]

    private struct BitWriter {
        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bitCount: Int = 0

        mutating func writeBits(_ value: UInt32, _ count: Int) {
            guard count > 0 else { return }
            let mask: UInt32 = count >= 32 ? UInt32.max : ((UInt32(1) << UInt32(count)) - 1)
            buffer |= (value & mask) << UInt32(bitCount)
            bitCount += count
            while bitCount >= 8 {
                bytes.append(UInt8(buffer & 0xFF))
                buffer >>= 8
                bitCount -= 8
            }
        }

        mutating func writeHuffman(_ code: UInt32, _ length: Int) {
            writeBits(Deflate.reverseBits(code, length), length)
        }

        mutating func finish() -> Data {
            if bitCount > 0 {
                bytes.append(UInt8(buffer & 0xFF))
                buffer = 0
                bitCount = 0
            }
            return Data(bytes)
        }
    }

    private static func reverseBits(_ value: UInt32, _ count: Int) -> UInt32 {
        var v = value
        var result: UInt32 = 0
        for _ in 0..<count {
            result = (result << 1) | (v & 1)
            v >>= 1
        }
        return result
    }

    private static func emitSymbol(_ symbol: Int, into writer: inout BitWriter) {
        switch symbol {
        case 0...143:
            writer.writeHuffman(UInt32(0x30 + symbol), 8)
        case 144...255:
            writer.writeHuffman(UInt32(0x190 + (symbol - 144)), 9)
        case 256...279:
            writer.writeHuffman(UInt32(symbol - 256), 7)
        default:
            writer.writeHuffman(UInt32(0xC0 + (symbol - 280)), 8)
        }
    }

    private static func lengthCode(for length: Int) -> Int {
        var index = 0
        for k in 0..<lengthBase.count where length >= lengthBase[k] {
            index = k
        }
        return index
    }

    private static func distanceCode(for distance: Int) -> Int {
        var index = 0
        for k in 0..<distanceBase.count where distance >= distanceBase[k] {
            index = k
        }
        return index
    }

    /// Compresses `data` into a raw DEFLATE stream (no zlib/gzip wrapper).
    public static func compress(_ data: Data) throws -> Data {
        guard data.count <= Int(UInt32.max) else { throw DeflateError.inputTooLarge }
        let input = [UInt8](data)
        let n = input.count

        var writer = BitWriter()
        writer.bytes.reserveCapacity(max(16, n / 2))
        // BFINAL = 1, BTYPE = 01 (fixed Huffman). Bits are written least-significant first.
        writer.writeBits(1, 1)
        writer.writeBits(1, 2)

        guard n >= minMatch else {
            for byte in input {
                emitSymbol(Int(byte), into: &writer)
            }
            emitSymbol(256, into: &writer)
            return writer.finish()
        }

        let hashMask = hashSize - 1
        var head = [Int32](repeating: -1, count: hashSize)
        var prev = [Int32](repeating: -1, count: windowSize)

        func hash(at position: Int) -> Int {
            let b0 = Int(input[position])
            let b1 = Int(input[position + 1])
            let b2 = Int(input[position + 2])
            return ((b0 << 10) ^ (b1 << 5) ^ b2) & hashMask
        }

        var i = 0
        while i < n {
            var bestLength = 0
            var bestDistance = 0

            if i + 2 < n {
                let h = hash(at: i)
                var candidate = Int(head[h])
                let minPosition = max(0, i - windowSize)
                let maxLength = min(maxMatch, n - i)
                var chain = 0

                while candidate >= minPosition && candidate < i && chain < maxChain {
                    if input[candidate] == input[i],
                       input[candidate + 1] == input[i + 1],
                       input[candidate + 2] == input[i + 2] {
                        var length = 3
                        while length < maxLength && input[candidate + length] == input[i + length] {
                            length += 1
                        }
                        if length > bestLength {
                            bestLength = length
                            bestDistance = i - candidate
                            if length == maxLength { break }
                        }
                    }
                    let next = Int(prev[candidate & windowMask])
                    if next >= candidate || next < 0 { break }
                    candidate = next
                    chain += 1
                }
            }

            if bestLength >= minMatch {
                let lIndex = lengthCode(for: bestLength)
                emitSymbol(257 + lIndex, into: &writer)
                let lExtra = lengthExtra[lIndex]
                if lExtra > 0 {
                    writer.writeBits(UInt32(bestLength - lengthBase[lIndex]), lExtra)
                }

                let dIndex = distanceCode(for: bestDistance)
                writer.writeHuffman(UInt32(dIndex), 5)
                let dExtra = distanceExtra[dIndex]
                if dExtra > 0 {
                    writer.writeBits(UInt32(bestDistance - distanceBase[dIndex]), dExtra)
                }

                let end = i + bestLength
                var p = i
                while p < end {
                    if p + 2 < n {
                        let h = hash(at: p)
                        prev[p & windowMask] = head[h]
                        head[h] = Int32(p)
                    }
                    p += 1
                }
                i = end
            } else {
                emitSymbol(Int(input[i]), into: &writer)
                if i + 2 < n {
                    let h = hash(at: i)
                    prev[i & windowMask] = head[h]
                    head[h] = Int32(i)
                }
                i += 1
            }
        }

        emitSymbol(256, into: &writer)
        return writer.finish()
    }
}
