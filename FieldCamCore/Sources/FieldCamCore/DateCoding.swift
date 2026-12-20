import Foundation

/// UTC ISO-8601 timestamps with millisecond precision, shared by JSON, CSV and file names.
public enum DateCoding {
    private static let lock = NSLock()
    private static let fractionalFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return f
    }()
    private static let plainFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f
    }()

    public static func iso8601String(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractionalFormatter.string(from: date)
    }

    public static func date(fromISO8601 string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if let d = fractionalFormatter.date(from: string) { return d }
        return plainFormatter.date(from: string)
    }

    public static func unixSeconds(_ date: Date) -> Double {
        date.timeIntervalSince1970
    }

    public static func configure(_ encoder: JSONEncoder) {
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(DateCoding.iso8601String(from: date))
        }
    }

    public static func configure(_ decoder: JSONDecoder) {
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                if let date = DateCoding.date(fromISO8601: string) { return date }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(string)")
            }
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an ISO-8601 date string")
        }
    }

    public static func makeEncoder(prettyPrinted: Bool = true) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        configure(encoder)
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        configure(decoder)
        return decoder
    }

    public static func encodeJSON<T: Encodable>(_ value: T, prettyPrinted: Bool = true) throws -> Data {
        var data = try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        if prettyPrinted { data.append(0x0A) }
        return data
    }

    public static func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try makeDecoder().decode(type, from: data)
    }
}

/// POSIX-locale number formatting used by CSV and text reports (never locale-dependent).
public enum NumberText {
    public static let posix = Locale(identifier: "en_US_POSIX")

    public static func fixed(_ value: Double, decimals: Int) -> String {
        String(format: "%.\(max(0, decimals))f", locale: posix, value)
    }

    public static func optional(_ value: Double?, decimals: Int) -> String {
        guard let value = value, value.isFinite else { return "" }
        return fixed(value, decimals: decimals)
    }

    public static func int(_ value: Int?) -> String {
        guard let value = value else { return "" }
        return String(value)
    }
}
