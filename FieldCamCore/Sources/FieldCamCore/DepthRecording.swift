import Foundation

/// Optional depth stream recorded alongside video. Depth is stored as tightly packed little-endian
/// UInt16 millimetres, row-major; 0 means invalid/missing depth. Each frame starts at the byte
/// offset recorded in DepthFrameMetadata.
public struct DepthCameraIntrinsics: Codable, Equatable, Sendable {
    public var fxPixels: Double
    public var fyPixels: Double
    public var cxPixels: Double
    public var cyPixels: Double
    public var referenceWidth: Int
    public var referenceHeight: Int

    public init(fxPixels: Double, fyPixels: Double, cxPixels: Double, cyPixels: Double, referenceWidth: Int, referenceHeight: Int) {
        self.fxPixels = fxPixels
        self.fyPixels = fyPixels
        self.cxPixels = cxPixels
        self.cyPixels = cyPixels
        self.referenceWidth = referenceWidth
        self.referenceHeight = referenceHeight
    }
}

public struct DepthFrameMetadata: Codable, Equatable, Sendable {
    public var index: Int
    /// Host-clock receipt time, comparable with the capture window and other telemetry samples.
    public var timestamp: Date
    /// Depth output presentation time in seconds (capture-session clock), when available.
    public var presentationTimeSeconds: Double?
    public var byteOffset: Int
    public var byteLength: Int
    public var minDepthMeters: Double?
    public var maxDepthMeters: Double?
    public var meanDepthMeters: Double?
}

public struct DepthRecordingInput: Codable, Equatable, Sendable {
    public static let frameDataPath = "data/depth/depth_frames.bin"
    public static let indexPath = "data/depth/index.json"
    public static let formatName = "uint16_millimetres_little_endian"

    public var frameFileURL: URL
    public var width: Int
    public var height: Int
    public var accuracy: String?
    public var quality: String?
    public var isFiltered: Bool
    public var intrinsics: DepthCameraIntrinsics?
    public var frames: [DepthFrameMetadata]

    public init(frameFileURL: URL, width: Int, height: Int, accuracy: String?, quality: String?, isFiltered: Bool, intrinsics: DepthCameraIntrinsics?, frames: [DepthFrameMetadata]) {
        self.frameFileURL = frameFileURL
        self.width = width
        self.height = height
        self.accuracy = accuracy
        self.quality = quality
        self.isFiltered = isFiltered
        self.intrinsics = intrinsics
        self.frames = frames
    }

    public var expectedByteLength: Int {
        frames.reduce(0) { partial, frame in
            let (sum, overflow) = partial.addingReportingOverflow(frame.byteLength)
            return overflow ? Int.max : sum
        }
    }
}

/// Contents of `data/depth/index.json`. Offsets point into `data/depth/depth_frames.bin`.
public struct DepthRecordingIndexDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var captureId: UUID
    public var format: String
    public var width: Int
    public var height: Int
    public var frameCount: Int
    public var durationSeconds: Double
    public var startTime: Date?
    public var endTime: Date?
    public var accuracy: String?
    public var quality: String?
    public var isFiltered: Bool
    public var intrinsics: DepthCameraIntrinsics?
    public var frameDataFile: String
    public var frames: [DepthFrameMetadata]

    public init(captureId: UUID, input: DepthRecordingInput) {
        self.schemaVersion = 1
        self.captureId = captureId
        self.format = DepthRecordingInput.formatName
        self.width = input.width
        self.height = input.height
        self.frameCount = input.frames.count
        self.startTime = input.frames.first?.timestamp
        self.endTime = input.frames.last?.timestamp
        self.durationSeconds = max(0, (input.frames.last?.timestamp ?? Date.distantPast).timeIntervalSince(input.frames.first?.timestamp ?? Date.distantPast))
        self.accuracy = input.accuracy
        self.quality = input.quality
        self.isFiltered = input.isFiltered
        self.intrinsics = input.intrinsics
        self.frameDataFile = DepthRecordingInput.frameDataPath
        self.frames = input.frames
    }
}

public enum DepthFrameWriterError: Error, LocalizedError {
    case invalidDimensions
    case frameSizeMismatch(expected: Int, actual: Int)
    case writerFinished
    case noFrames

    public var errorDescription: String? {
        switch self {
        case .invalidDimensions: return "Depth frame dimensions must be positive."
        case .frameSizeMismatch(let expected, let actual): return "Depth frame has \(actual) pixels; expected \(expected)."
        case .writerFinished: return "The depth recorder has already been finished."
        case .noFrames: return "No depth frames were recorded."
        }
    }
}

/// Streaming depth writer. Each append writes exactly one tightly packed UInt16 frame to the file
/// and retains only its small metadata record in memory.
public final class DepthFrameWriter {
    public let directoryURL: URL
    public let frameFileURL: URL
    public let width: Int
    public let height: Int
    private let accuracy: String?
    private let quality: String?
    private let isFiltered: Bool
    private let intrinsics: DepthCameraIntrinsics?
    private let handle: FileHandle
    private var frames: [DepthFrameMetadata] = []
    private var nextOffset = 0
    private var finished = false

    /// Bytes durably written for the active depth stream (owned by the depth callback queue).
    public var bytesWritten: Int { nextOffset }

    public init(directoryURL: URL, width: Int, height: Int, accuracy: String?, quality: String?, isFiltered: Bool, intrinsics: DepthCameraIntrinsics?) throws {
        guard width > 0, height > 0 else { throw DepthFrameWriterError.invalidDimensions }
        self.directoryURL = directoryURL
        self.width = width
        self.height = height
        self.accuracy = accuracy
        self.quality = quality
        self.isFiltered = isFiltered
        self.intrinsics = intrinsics
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        self.frameFileURL = directoryURL.appendingPathComponent("depth_frames.bin")
        guard fm.createFile(atPath: frameFileURL.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        self.handle = try FileHandle(forWritingTo: frameFileURL)
    }

    public func append(timestamp: Date, presentationTimeSeconds: Double? = nil, depthMillimetres: [UInt16]) throws {
        guard !finished else { throw DepthFrameWriterError.writerFinished }
        let expected = width * height
        guard depthMillimetres.count == expected else { throw DepthFrameWriterError.frameSizeMismatch(expected: expected, actual: depthMillimetres.count) }
        let little = depthMillimetres.map { $0.littleEndian }
        let data = little.withUnsafeBufferPointer { Data(buffer: $0) }
        try handle.write(contentsOf: data)
        var minValue = UInt16.max
        var maxValue: UInt16 = 0
        var sum = 0.0
        var validCount = 0
        for value in depthMillimetres where value > 0 && value < UInt16.max {
            minValue = min(minValue, value)
            maxValue = max(maxValue, value)
            sum += Double(value)
            validCount += 1
        }
        frames.append(DepthFrameMetadata(
            index: frames.count, timestamp: timestamp, presentationTimeSeconds: presentationTimeSeconds,
            byteOffset: nextOffset, byteLength: data.count,
            minDepthMeters: validCount > 0 ? Double(minValue) / 1000.0 : nil,
            maxDepthMeters: validCount > 0 ? Double(maxValue) / 1000.0 : nil,
            meanDepthMeters: validCount > 0 ? sum / Double(validCount) / 1000.0 : nil
        ))
        nextOffset += data.count
    }

    public func finish() throws -> DepthRecordingInput {
        guard !finished else { throw DepthFrameWriterError.writerFinished }
        finished = true
        try handle.close()
        guard !frames.isEmpty else { throw DepthFrameWriterError.noFrames }
        return DepthRecordingInput(frameFileURL: frameFileURL, width: width, height: height, accuracy: accuracy, quality: quality, isFiltered: isFiltered, intrinsics: intrinsics, frames: frames)
    }

    public func cancel() {
        guard !finished else { return }
        finished = true
        try? handle.close()
        try? FileManager.default.removeItem(at: directoryURL)
    }
}
