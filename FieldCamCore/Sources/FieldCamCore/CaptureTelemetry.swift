import Foundation

/// On-disk JSON-Lines sample logs for a long video recording. The logs are written while the camera records
/// and are converted to the normal capture sidecar files with constant memory. The directory can be removed
/// once the capture has been archived.
public struct CaptureTelemetryLog: Codable, Sendable {
    public var directoryURL: URL
    public var locationURL: URL
    public var headingURL: URL
    public var orientationURL: URL
    public var sensorURL: URL
    public var estimatedVelocityURL: URL

    public init(directoryURL: URL, id: UUID) {
        self.directoryURL = directoryURL
        self.locationURL = directoryURL.appendingPathComponent("\(id.uuidString).location.jsonl")
        self.headingURL = directoryURL.appendingPathComponent("\(id.uuidString).heading.jsonl")
        self.orientationURL = directoryURL.appendingPathComponent("\(id.uuidString).orientation.jsonl")
        self.sensorURL = directoryURL.appendingPathComponent("\(id.uuidString).sensor.jsonl")
        self.estimatedVelocityURL = directoryURL.appendingPathComponent("\(id.uuidString).estimated-velocity.jsonl")
    }

    public var allFileURLs: [URL] {
        [locationURL, headingURL, orientationURL, sensorURL, estimatedVelocityURL]
    }
}

private final class TelemetryJSONLWriter {
    let url: URL
    private let handle: FileHandle
    private let encoder: JSONEncoder
    private var buffer = Data()
    private var closed = false

    init(url: URL) throws {
        self.url = url
        self.encoder = DateCoding.makeEncoder(prettyPrinted: false)
        // High-precision numeric timestamps preserve the original sample dates across the log round trip.
        self.encoder.dateEncodingStrategy = .secondsSince1970
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.handle = try FileHandle(forWritingTo: url)
    }

    func append<T: Encodable>(_ value: T) throws {
        var data = try encoder.encode(value)
        data.append(0x0A)
        buffer.append(data)
        if buffer.count >= 262_144 { try flush() }
    }

    func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    func close() throws {
        guard !closed else { return }
        try flush()
        try handle.close()
        closed = true
    }

    deinit {
        if !closed { try? close() }
    }
}

/// Appends live sensor samples to bounded disk buffers while a video is recording. Call from the same
/// actor that receives the samples (the app's camera view model); it is not synchronized.
public final class CaptureTelemetryRecorder {
    public let log: CaptureTelemetryLog
    private let locationWriter: TelemetryJSONLWriter
    private let headingWriter: TelemetryJSONLWriter
    private let orientationWriter: TelemetryJSONLWriter
    private let sensorWriter: TelemetryJSONLWriter
    private let estimatedVelocityWriter: TelemetryJSONLWriter
    private var finished = false
    private var failure: Error?

    public init(directoryURL: URL, id: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let log = CaptureTelemetryLog(directoryURL: directoryURL, id: id)
        self.log = log
        do {
            self.locationWriter = try TelemetryJSONLWriter(url: log.locationURL)
            self.headingWriter = try TelemetryJSONLWriter(url: log.headingURL)
            self.orientationWriter = try TelemetryJSONLWriter(url: log.orientationURL)
            self.sensorWriter = try TelemetryJSONLWriter(url: log.sensorURL)
            self.estimatedVelocityWriter = try TelemetryJSONLWriter(url: log.estimatedVelocityURL)
        } catch {
            try? fm.removeItem(at: directoryURL)
            throw error
        }
    }

    private func append(_ body: () throws -> Void) {
        guard !finished, failure == nil else { return }
        do { try body() } catch { failure = error }
    }

    public func append(location sample: LocationSample) {
        append { try self.locationWriter.append(sample) }
    }

    public func append(heading sample: HeadingSample) {
        append { try self.headingWriter.append(sample) }
    }

    public func append(orientation sample: OrientationSample) {
        append { try self.orientationWriter.append(sample) }
    }

    public func append(sensor sample: SensorSample) {
        append { try self.sensorWriter.append(sample) }
    }

    public func append(estimatedVelocity sample: EstimatedVelocitySample) {
        append { try self.estimatedVelocityWriter.append(sample) }
    }

    public func append(_ snapshot: SensorSnapshot) {
        if let location = snapshot.location { append(location: location) }
        if let heading = snapshot.heading { append(heading: heading) }
        if let orientation = snapshot.orientation { append(orientation: orientation) }
        if let motion = snapshot.motion { append(sensor: motion) }
    }

    public func append(_ clip: CaptureSampleClip) {
        for sample in clip.locations { append(location: sample) }
        for sample in clip.headings { append(heading: sample) }
        for sample in clip.orientations { append(orientation: sample) }
        for sample in clip.sensors { append(sensor: sample) }
        for sample in clip.estimatedVelocitySamples { append(estimatedVelocity: sample) }
    }

    /// Flushes and closes all logs. The returned URLs remain valid until the caller removes the directory.
    @discardableResult
    public func finish() throws -> CaptureTelemetryLog {
        guard !finished else {
            if let failure { throw failure }
            return log
        }
        finished = true
        var firstError = failure
        for writer in [locationWriter, headingWriter, orientationWriter, sensorWriter, estimatedVelocityWriter] {
            do { try writer.close() } catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
        return log
    }
}
