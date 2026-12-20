import Foundation

public enum InflateError: Error, LocalizedError {
    case unexpectedEndOfInput
    case unsupportedBlockType(Int)
    case invalidStoredBlock
    case invalidHuffmanCode
    case invalidLengthSymbol(Int)
    case invalidDistance
    case invalidDistanceSymbol(Int)
    case sizeMismatch(expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .unexpectedEndOfInput: return "DEFLATE stream ended unexpectedly."
        case .unsupportedBlockType(let type): return "Unsupported DEFLATE block type \(type) (only stored and fixed-Huffman blocks are supported)."
        case .invalidStoredBlock: return "Invalid stored DEFLATE block."
        case .invalidHuffmanCode: return "Invalid fixed Huffman code."
        case .invalidLengthSymbol(let symbol): return "Invalid length symbol \(symbol)."
        case .invalidDistance: return "Match distance exceeds the decompressed output."
        case .invalidDistanceSymbol(let symbol): return "Invalid distance symbol \(symbol)."
        case .sizeMismatch(let expected, let actual): return "Decompressed size mismatch: expected \(expected), got \(actual)."
        }
    }
}

/// Small raw-DEFLATE decoder (stored blocks and fixed-Huffman blocks). It is the exact counterpart of
/// `Deflate.compress` and lets FieldCam open its own archives without any system zlib dependency.
public enum Inflate {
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

    private struct BitReader {
        let bytes: [UInt8]
        var byteIndex = 0
        var bitIndex = 0

        mutating func readBit() throws -> Int {
            guard byteIndex < bytes.count else { throw InflateError.unexpectedEndOfInput }
            let bit = (Int(bytes[byteIndex]) >> bitIndex) & 1
            bitIndex += 1
            if bitIndex == 8 {
                bitIndex = 0
                byteIndex += 1
            }
            return bit
        }

        /// LSB-first integer used for headers, lengths and extra bits.
        mutating func readBitsLSB(_ count: Int) throws -> Int {
            var value = 0
            for i in 0..<count {
                value |= (try readBit()) << i
            }
            return value
        }

        /// MSB-first integer used for Huffman code words.
        mutating func readBitsMSB(_ count: Int) throws -> Int {
            var value = 0
            for _ in 0..<count {
                value = (value << 1) | (try readBit())
            }
            return value
        }

        mutating func alignToByte() {
            if bitIndex != 0 {
                bitIndex = 0
                byteIndex += 1
            }
        }

        mutating func readByte() throws -> UInt8 {
            guard byteIndex < bytes.count else { throw InflateError.unexpectedEndOfInput }
            let byte = bytes[byteIndex]
            byteIndex += 1
            return byte
        }
    }

    private static func decodeFixedSymbol(_ reader: inout BitReader) throws -> Int {
        var code = 0
        for length in 1...9 {
            code = (code << 1) | (try reader.readBit())
            switch length {
            case 7:
                if code <= 0x17 { return 256 + code }            // 256..279 -> 0000000..0010111
            case 8:
                if code >= 0x30 && code <= 0xBF { return code - 0x30 }        // 0..143
                if code >= 0xC0 && code <= 0xC7 { return 280 + (code - 0xC0) } // 280..287
            case 9:
                if code >= 0x190 && code <= 0x1FF { return 144 + (code - 0x190) } // 144..255
            default:
                break
            }
        }
        throw InflateError.invalidHuffmanCode
    }

    private static func lengthIndex(for length: Int) -> Int? {
        var result: Int?
        for i in 0..<lengthBase.count where lengthBase[i] <= length {
            result = i
        }
        guard let index = result else { return nil }
        let maxValue = lengthBase[index] + ((1 << lengthExtra[index]) - 1)
        return length <= maxValue ? index : nil
    }

    private static func distanceIndex(for distance: Int) -> Int? {
        var result: Int?
        for i in 0..<distanceBase.count where distanceBase[i] <= distance {
            result = i
        }
        guard let index = result else { return nil }
        let maxValue = distanceBase[index] + ((1 << distanceExtra[index]) - 1)
        return distance <= maxValue ? index : nil
    }

    public static func decompress(_ data: Data, expectedSize: Int? = nil) throws -> Data {
        var reader = BitReader(bytes: [UInt8](data))
        var output: [UInt8] = []
        if let expectedSize = expectedSize, expectedSize > 0 {
            output.reserveCapacity(expectedSize)
        }

        var isFinal = false
        while !isFinal {
            isFinal = (try reader.readBit()) == 1
            let blockType = try reader.readBitsLSB(2)
            switch blockType {
            case 0:
                reader.alignToByte()
                let lenLow = Int(try reader.readByte())
                let lenHigh = Int(try reader.readByte())
                let length = lenLow | (lenHigh << 8)
                let nlenLow = Int(try reader.readByte())
                let nlenHigh = Int(try reader.readByte())
                let nlength = nlenLow | (nlenHigh << 8)
                guard (length ^ 0xFFFF) == nlength else { throw InflateError.invalidStoredBlock }
                for _ in 0..<length {
                    output.append(try reader.readByte())
                }
            case 1:
                while true {
                    let symbol = try decodeFixedSymbol(&reader)
                    if symbol < 256 {
                        output.append(UInt8(symbol))
                    } else if symbol == 256 {
                        break
                    } else {
                        let lIndex = symbol - 257
                        guard lIndex >= 0 && lIndex < lengthBase.count else {
                            throw InflateError.invalidLengthSymbol(symbol)
                        }
                        let extraLength = lengthExtra[lIndex]
                        let length = lengthBase[lIndex] + (extraLength > 0 ? try reader.readBitsLSB(extraLength) : 0)
                        let distanceCode = try reader.readBitsMSB(5)
                        guard distanceCode >= 0 && distanceCode < distanceBase.count else {
                            throw InflateError.invalidDistanceSymbol(distanceCode)
                        }
                        let extraDistance = distanceExtra[distanceCode]
                        let distance = distanceBase[distanceCode] + (extraDistance > 0 ? try reader.readBitsLSB(extraDistance) : 0)
                        guard distance >= 1 && distance <= output.count else {
                            throw InflateError.invalidDistance
                        }
                        for _ in 0..<length {
                            output.append(output[output.count - distance])
                        }
                    }
                }
            default:
                throw InflateError.unsupportedBlockType(blockType)
            }
        }

        if let expectedSize = expectedSize, output.count != expectedSize {
            throw InflateError.sizeMismatch(expected: expectedSize, actual: output.count)
        }
        return Data(output)
    }
}
