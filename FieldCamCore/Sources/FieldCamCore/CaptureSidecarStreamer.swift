import Foundation

struct PreparedCaptureFile {
    var path: String
    var role: String
    var contentType: String
    var recordCount: Int?
    var digest: FileDigest
    var fileURL: URL
    var compression: ZipCompression = .automatic

    var captureFile: CaptureFile {
        CaptureFile(
            path: path,
            role: role,
            contentType: contentType,
            byteSize: digest.byteSize,
            sha256: digest.sha256,
            recordCount: recordCount
        )
    }
}

struct CaptureStreamingSidecarResult {
    var files: [PreparedCaptureFile]
    var summary: CaptureDataSummary
    var counts: CaptureSampleCounts
}

private final class StreamingTextWriter {
    let url: URL
    private let handle: FileHandle
    private var buffer = Data()
    private var closed = false

    init(url: URL) throws {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.handle = try FileHandle(forWritingTo: url)
    }

    func write(_ text: String) throws {
        try write(data: Data(text.utf8))
    }

    func write(data: Data) throws {
        guard !closed else { throw CocoaError(.fileWriteUnknown) }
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

private struct LocationAccumulator {
    var count = 0
    private var first: LocationSample?
    private var last: LocationSample?
    private var previous: LocationSample?
    private var distance = 0.0
    private var maxSpeed = 0.0
    private var speedSum = 0.0
    private var speedCount = 0
    private var minLatitude = 0.0
    private var maxLatitude = 0.0
    private var minLongitude = 0.0
    private var maxLongitude = 0.0

    mutating func add(_ sample: LocationSample) {
        if first == nil {
            first = sample
            minLatitude = sample.latitude
            maxLatitude = sample.latitude
            minLongitude = sample.longitude
            maxLongitude = sample.longitude
        }
        if let previous {
            distance += CaptureSummaryBuilder.haversineMeters(previous, sample)
        }
        minLatitude = min(minLatitude, sample.latitude)
        maxLatitude = max(maxLatitude, sample.latitude)
        minLongitude = min(minLongitude, sample.longitude)
        maxLongitude = max(maxLongitude, sample.longitude)
        if sample.speed >= 0 {
            maxSpeed = max(maxSpeed, sample.speed)
            speedSum += sample.speed
            speedCount += 1
        }
        previous = sample
        last = sample
        count += 1
    }

    func summary() -> LocationSummary? {
        guard let first, let last else { return nil }
        return LocationSummary(
            sampleCount: count,
            distanceMeters: distance,
            start: first,
            end: last,
            minLatitude: minLatitude,
            maxLatitude: maxLatitude,
            minLongitude: minLongitude,
            maxLongitude: maxLongitude,
            maxSpeedMetersPerSecond: maxSpeed,
            meanSpeedMetersPerSecond: speedCount > 0 ? speedSum / Double(speedCount) : 0
        )
    }
}

private struct HeadingValueAccumulator {
    var usableCount = 0
    private(set) var first: Double?
    private(set) var last: Double?
    private(set) var minValue: Double?
    private(set) var maxValue: Double?
    private(set) var travel = 0.0
    private var previous: Double?

    mutating func add(_ degrees: Double) {
        let normalized = CaptureSummaryBuilder.normalizeHeading(degrees)
        if first == nil { first = normalized }
        if minValue == nil { minValue = normalized }
        minValue = min(minValue ?? normalized, normalized)
        maxValue = max(maxValue ?? normalized, normalized)
        if let previous {
            travel += abs(CaptureSummaryBuilder.shortestDelta(from: previous, to: normalized))
        }
        previous = normalized
        last = normalized
        usableCount += 1
    }
}

private struct OrientationAccumulator {
    var headingCount = 0
    var orientationCount = 0
    private var headingValues = HeadingValueAccumulator()
    private var orientationHeadingValues = HeadingValueAccumulator()
    private var rollCount = 0
    private var rollSum = 0.0
    private var rollMin = 0.0
    private var rollMax = 0.0
    private var pitchCount = 0
    private var pitchSum = 0.0
    private var pitchMin = 0.0
    private var pitchMax = 0.0
    private var postureCounts: [DevicePosture: Int] = [:]

    mutating func add(_ heading: HeadingSample) {
        headingCount += 1
        if let trueHeading = heading.trueHeading {
            headingValues.add(trueHeading)
        } else if heading.magneticHeading >= 0 {
            headingValues.add(heading.magneticHeading)
        }
    }

    mutating func add(_ orientation: OrientationSample) {
        orientationCount += 1
        if let trueHeading = orientation.trueHeadingDegrees {
            orientationHeadingValues.add(trueHeading)
        } else if let magnetic = orientation.magneticHeadingDegrees {
            orientationHeadingValues.add(magnetic)
        }
        if rollCount == 0 { rollMin = orientation.rollDegrees; rollMax = orientation.rollDegrees }
        rollSum += orientation.rollDegrees
        rollMin = min(rollMin, orientation.rollDegrees)
        rollMax = max(rollMax, orientation.rollDegrees)
        rollCount += 1
        if pitchCount == 0 { pitchMin = orientation.pitchDegrees; pitchMax = orientation.pitchDegrees }
        pitchSum += orientation.pitchDegrees
        pitchMin = min(pitchMin, orientation.pitchDegrees)
        pitchMax = max(pitchMax, orientation.pitchDegrees)
        pitchCount += 1
        if orientation.posture != .unknown { postureCounts[orientation.posture, default: 0] += 1 }
    }

    func summary() -> OrientationSummary? {
        guard headingCount > 0 || orientationCount > 0 else { return nil }
        let heading = headingCount > 0 ? headingValues : orientationHeadingValues
        let dominant = postureCounts.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key.rawValue > rhs.key.rawValue }
            return lhs.value < rhs.value
        }?.key ?? .unknown
        return OrientationSummary(
            orientationSampleCount: orientationCount,
            headingSampleCount: headingCount,
            startHeadingDegrees: heading.first,
            endHeadingDegrees: heading.last,
            minHeadingDegrees: heading.minValue,
            maxHeadingDegrees: heading.maxValue,
            headingTravelDegrees: heading.travel,
            rollMeanDegrees: rollCount > 0 ? rollSum / Double(rollCount) : 0,
            pitchMeanDegrees: pitchCount > 0 ? pitchSum / Double(pitchCount) : 0,
            rollPeakToPeakDegrees: rollCount > 0 ? rollMax - rollMin : 0,
            pitchPeakToPeakDegrees: pitchCount > 0 ? pitchMax - pitchMin : 0,
            dominantPosture: dominant
        )
    }
}

private struct ChannelAccumulator {
    private var count = 0
    private var sum = 0.0
    private var sumSquares = 0.0
    private var low = 0.0
    private var high = 0.0

    mutating func add(_ value: Double) {
        if count == 0 { low = value; high = value }
        count += 1
        sum += value
        sumSquares += value * value
        low = min(low, value)
        high = max(high, value)
    }

    func stats() -> ChannelStats {
        guard count > 0 else { return ChannelStats(count: 0, min: 0, max: 0, mean: 0, rms: 0) }
        return ChannelStats(count: count, min: low, max: high, mean: sum / Double(count), rms: sqrt(sumSquares / Double(count)))
    }
}

private struct EstimatedVelocityAccumulator {
    private var count = 0
    private var firstTime: Date?
    private var lastTime: Date?
    private var minSpeed = Double.greatestFiniteMagnitude
    private var maxSpeed = 0.0
    private var speedSum = 0.0
    private var source: EstimatedVelocitySource?
    private var quality: EstimatedVelocityQuality?

    mutating func add(_ sample: EstimatedVelocitySample) {
        if firstTime == nil { firstTime = sample.timestamp; source = sample.source; quality = sample.quality }
        lastTime = sample.timestamp
        count += 1
        let speed = sample.speedMetersPerSecond
        guard speed.isFinite else { return }
        minSpeed = min(minSpeed, speed)
        maxSpeed = max(maxSpeed, speed)
        speedSum += speed
    }

    func summary() -> EstimatedVelocitySummary? {
        guard count > 0, let firstTime, let lastTime, let source, let quality, minSpeed.isFinite else { return nil }
        return EstimatedVelocitySummary(
            sampleCount: count,
            durationSeconds: max(0, lastTime.timeIntervalSince(firstTime)),
            startTime: firstTime,
            endTime: lastTime,
            minSpeedMetersPerSecond: minSpeed,
            meanSpeedMetersPerSecond: speedSum / Double(count),
            maxSpeedMetersPerSecond: maxSpeed,
            source: source,
            quality: quality
        )
    }
}

private struct SensorAccumulator {
    private var count = 0
    private var firstTime: Date?
    private var lastTime: Date?
    private var uax = ChannelAccumulator(); private var uay = ChannelAccumulator(); private var uaz = ChannelAccumulator()
    private var gx = ChannelAccumulator(); private var gy = ChannelAccumulator(); private var gz = ChannelAccumulator()
    private var rx = ChannelAccumulator(); private var ry = ChannelAccumulator(); private var rz = ChannelAccumulator()
    private var mx = ChannelAccumulator(); private var my = ChannelAccumulator(); private var mz = ChannelAccumulator()
    private var pressure = ChannelAccumulator(); private var relativeAltitude = ChannelAccumulator()
    private var accelerationMagnitudePeak = 0.0
    private var accelerationMagnitudeSquares = 0.0
    private var rotationMagnitudePeak = 0.0
    private var rotationMagnitudeSquares = 0.0
    private var magneticMagnitudeSum = 0.0

    mutating func add(_ sample: SensorSample) {
        if firstTime == nil { firstTime = sample.timestamp }
        lastTime = sample.timestamp
        count += 1
        uax.add(sample.userAccelerationXG); uay.add(sample.userAccelerationYG); uaz.add(sample.userAccelerationZG)
        gx.add(sample.gravityXG); gy.add(sample.gravityYG); gz.add(sample.gravityZG)
        rx.add(sample.rotationRateXRadS); ry.add(sample.rotationRateYRadS); rz.add(sample.rotationRateZRadS)
        mx.add(sample.magneticFieldXMicrotesla); my.add(sample.magneticFieldYMicrotesla); mz.add(sample.magneticFieldZMicrotesla)
        if let value = sample.pressureHectopascals { pressure.add(value) }
        if let value = sample.relativeAltitudeMeters { relativeAltitude.add(value) }
        let acceleration = sample.userAccelerationMagnitudeG
        accelerationMagnitudePeak = max(accelerationMagnitudePeak, acceleration)
        accelerationMagnitudeSquares += acceleration * acceleration
        let rotation = sample.rotationRateMagnitudeRadS
        rotationMagnitudePeak = max(rotationMagnitudePeak, rotation)
        rotationMagnitudeSquares += rotation * rotation
        magneticMagnitudeSum += sample.magneticFieldMagnitudeMicrotesla
    }

    func summary() -> SensorSummary? {
        guard count > 0, let firstTime, let lastTime else { return nil }
        let duration = max(0, lastTime.timeIntervalSince(firstTime))
        let n = Double(count)
        return SensorSummary(
            sampleCount: count,
            durationSeconds: duration,
            effectiveSampleRateHz: duration > 0 ? Double(max(0, count - 1)) / duration : 0,
            userAccelerationXG: uax.stats(), userAccelerationYG: uay.stats(), userAccelerationZG: uaz.stats(),
            gravityXG: gx.stats(), gravityYG: gy.stats(), gravityZG: gz.stats(),
            rotationRateXRadS: rx.stats(), rotationRateYRadS: ry.stats(), rotationRateZRadS: rz.stats(),
            magneticFieldXMicrotesla: mx.stats(), magneticFieldYMicrotesla: my.stats(), magneticFieldZMicrotesla: mz.stats(),
            accelerationMagnitudePeakG: accelerationMagnitudePeak,
            accelerationMagnitudeRMSG: sqrt(accelerationMagnitudeSquares / n),
            rotationRateMagnitudePeakRadS: rotationMagnitudePeak,
            rotationRateMagnitudeRMSRadS: sqrt(rotationMagnitudeSquares / n),
            magneticFieldMagnitudeMeanMicrotesla: magneticMagnitudeSum / n,
            pressureHectopascals: pressure.stats(),
            relativeAltitudeMeters: relativeAltitude.stats()
        )
    }
}

enum CaptureSidecarStreamer {
    private static let locationUnits = "{\"altitude\":\"meters\",\"course\":\"degrees clockwise from true north\",\"horizontalAccuracy\":\"meters\",\"latitude\":\"degrees\",\"longitude\":\"degrees\",\"speed\":\"m/s\",\"verticalAccuracy\":\"meters\"}"
    private static let orientationUnits = "{\"heading\":\"degrees clockwise from north\",\"pitch\":\"degrees\",\"roll\":\"degrees\",\"yaw\":\"degrees (0..<360)\"}"
    private static let sensorUnits = "{\"attitude\":\"degrees\",\"gravity\":\"g\",\"magneticField\":\"microtesla\",\"pressure\":\"hPa\",\"relativeAltitude\":\"meters\",\"rotationRate\":\"rad/s\",\"userAcceleration\":\"g (1 g = 9.80665 m/s^2)\"}"
    private static let estimatedVelocityUnits = "{\"speed\":\"m/s (estimated magnitude)\",\"velocityX\":\"m/s\",\"velocityY\":\"m/s\",\"velocityZ\":\"m/s\",\"direction\":\"degrees clockwise from true north\",\"distance\":\"metres\",\"stepFrequency\":\"steps/s\"}"

    static func build(
        captureId: UUID,
        options: CaptureOptions,
        window: CaptureWindow,
        log: CaptureTelemetryLog,
        outputDirectory: URL
    ) throws -> CaptureStreamingSidecarResult {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let lower = window.start.addingTimeInterval(-0.001)
        let upper = window.end.addingTimeInterval(0.001)
        func inside(_ date: Date) -> Bool { date >= lower && date <= upper }

        var files: [PreparedCaptureFile] = []
        var counts = CaptureSampleCounts()
        var locationSummary: LocationSummary?
        var orientationSummary: OrientationSummary?
        var sensorSummary: SensorSummary?
        var estimatedVelocitySummary: EstimatedVelocitySummary?

        if options.recordLocation {
            var accumulator = LocationAccumulator()
            try forEachSample(url: log.locationURL, type: LocationSample.self) { sample in
                if inside(sample.timestamp) { accumulator.add(sample) }
            }
            if let summary = accumulator.summary() {
                counts.locations = summary.sampleCount
                locationSummary = summary
                files += try writeLocationFiles(captureId: captureId, log: log, inside: inside, summary: summary, outputDirectory: outputDirectory)
            }
        }

        if options.recordOrientation {
            var accumulator = OrientationAccumulator()
            try forEachSample(url: log.headingURL, type: HeadingSample.self) { sample in
                if inside(sample.timestamp) { accumulator.add(sample) }
            }
            try forEachSample(url: log.orientationURL, type: OrientationSample.self) { sample in
                if inside(sample.timestamp) { accumulator.add(sample) }
            }
            counts.headings = accumulator.headingCount
            counts.orientations = accumulator.orientationCount
            if let summary = accumulator.summary() {
                orientationSummary = summary
                files += try writeOrientationFiles(captureId: captureId, log: log, inside: inside, headingCount: accumulator.headingCount, orientationCount: accumulator.orientationCount, summary: summary, outputDirectory: outputDirectory)
            }
        }

        if options.recordSensors {
            var accumulator = SensorAccumulator()
            try forEachSample(url: log.sensorURL, type: SensorSample.self) { sample in
                if inside(sample.timestamp) { accumulator.add(sample) }
            }
            if let summary = accumulator.summary() {
                counts.sensors = summary.sampleCount
                sensorSummary = summary
                files += try writeSensorFiles(captureId: captureId, log: log, inside: inside, summary: summary, outputDirectory: outputDirectory, windowStart: window.start)
            }
        }

        if FileManager.default.fileExists(atPath: log.estimatedVelocityURL.path) {
            var accumulator = EstimatedVelocityAccumulator()
            try forEachSample(url: log.estimatedVelocityURL, type: EstimatedVelocitySample.self) { sample in
                if inside(sample.timestamp) { accumulator.add(sample) }
            }
            if let summary = accumulator.summary() {
                counts.estimatedVelocities = summary.sampleCount
                estimatedVelocitySummary = summary
                files += try writeEstimatedVelocityFiles(captureId: captureId, log: log, inside: inside, summary: summary, outputDirectory: outputDirectory, windowStart: window.start)
            }
        }

        return CaptureStreamingSidecarResult(
            files: files,
            summary: CaptureDataSummary(location: locationSummary, orientation: orientationSummary, sensors: sensorSummary, estimatedVelocity: estimatedVelocitySummary),
            counts: counts
        )
    }

    // MARK: JSONL reading

    private static func forEachSample<T: Decodable>(url: URL, type: T.Type, _ body: (T) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let decoder = DateCoding.makeDecoder()
        var buffer = Data()

        func decode(_ start: Data.Index, _ end: Data.Index) throws {
            guard end > start else { return }
            guard let line = String(data: buffer[start..<end], encoding: .utf8) else { return }
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            let sample = try decoder.decode(T.self, from: Data(line.utf8))
            try body(sample)
        }

        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            buffer.append(chunk)
            var lineStart = buffer.startIndex
            var index = lineStart
            while index < buffer.endIndex {
                if buffer[index] == 0x0A {
                    try decode(lineStart, index)
                    index += 1
                    lineStart = index
                } else {
                    index += 1
                }
            }
            if lineStart > buffer.startIndex { buffer.removeSubrange(buffer.startIndex..<lineStart) }
        }
        if !buffer.isEmpty { try decode(buffer.startIndex, buffer.endIndex) }
    }

    // MARK: Location

    private static func locationFeaturesHeader(captureId: UUID) -> String {
        "{\"type\":\"FeatureCollection\",\"name\":\"FieldCam location \(captureId.uuidString)\",\"features\":["
    }

    private static func locationPointData(_ sample: LocationSample, captureId: UUID) throws -> Data {
        var properties: [String: Any] = [
            "kind": "sample",
            "captureId": captureId.uuidString,
            "timestamp": DateCoding.iso8601String(from: sample.timestamp),
            "altitudeMeters": sample.altitude,
            "horizontalAccuracyMeters": sample.horizontalAccuracy,
            "verticalAccuracyMeters": sample.verticalAccuracy,
            "speedMetersPerSecond": sample.speed,
            "courseDegrees": sample.course
        ]
        if let floor = sample.floor { properties["floor"] = floor }
        let feature: [String: Any] = [
            "type": "Feature",
            "properties": properties,
            "geometry": ["type": "Point", "coordinates": [sample.longitude, sample.latitude, sample.altitude]]
        ]
        return try JSONSerialization.data(withJSONObject: feature, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func writeLocationFiles(
        captureId: UUID,
        log: CaptureTelemetryLog,
        inside: (Date) -> Bool,
        summary: LocationSummary,
        outputDirectory: URL
    ) throws -> [PreparedCaptureFile] {
        let jsonURL = outputDirectory.appendingPathComponent("location.json")
        let csvURL = outputDirectory.appendingPathComponent("location.csv")
        let geoURL = outputDirectory.appendingPathComponent("location.geojson")
        let jsonWriter = try StreamingTextWriter(url: jsonURL)
        let csvWriter = try StreamingTextWriter(url: csvURL)
        let geoWriter = try StreamingTextWriter(url: geoURL)
        defer { try? jsonWriter.close(); try? csvWriter.close(); try? geoWriter.close() }
        let encoder = DateCoding.makeEncoder(prettyPrinted: false)

        try jsonWriter.write("{\"captureId\":\"\(captureId.uuidString)\",\"coordinateSystem\":\"WGS84\",\"count\":\(summary.sampleCount),\"samples\":[")
        try csvWriter.write(CaptureCSV.locationHeader + "\n")
        try geoWriter.write(locationFeaturesHeader(captureId: captureId))

        var firstSample = true
        var firstFeature = true
        try forEachSample(url: log.locationURL, type: LocationSample.self) { sample in
            guard inside(sample.timestamp) else { return }
            if !firstSample { try jsonWriter.write(",") }
            try jsonWriter.write(data: encoder.encode(sample))
            firstSample = false
            try csvWriter.write(CaptureCSV.locationRow(sample) + "\n")
            if !firstFeature { try geoWriter.write(",") }
            try geoWriter.write(data: locationPointData(sample, captureId: captureId))
            firstFeature = false
        }
        try jsonWriter.write("],\"schemaVersion\":1,\"units\":\(locationUnits)}\n")

        if summary.sampleCount >= 2 {
            let properties: [String: Any] = [
                "kind": "track",
                "captureId": captureId.uuidString,
                "pointCount": summary.sampleCount,
                "startTime": DateCoding.iso8601String(from: summary.start.timestamp),
                "endTime": DateCoding.iso8601String(from: summary.end.timestamp)
            ]
            let propsData = try JSONSerialization.data(withJSONObject: properties, options: [.sortedKeys, .withoutEscapingSlashes])
            let props = String(decoding: propsData, as: UTF8.self)
            if !firstFeature { try geoWriter.write(",") }
            try geoWriter.write("{\"type\":\"Feature\",\"properties\":\(props),\"geometry\":{\"type\":\"LineString\",\"coordinates\":[")
            var firstCoordinate = true
            try forEachSample(url: log.locationURL, type: LocationSample.self) { sample in
                guard inside(sample.timestamp) else { return }
                if !firstCoordinate { try geoWriter.write(",") }
                let coordinate = try JSONSerialization.data(withJSONObject: [sample.longitude, sample.latitude, sample.altitude], options: [.withoutEscapingSlashes])
                try geoWriter.write(data: coordinate)
                firstCoordinate = false
            }
            try geoWriter.write("]}}")
        }
        try geoWriter.write("]}\n")

        try jsonWriter.close()
        try csvWriter.close()
        try geoWriter.close()
        return [
            try prepared(jsonURL, path: "data/location.json", role: "location-json", contentType: "application/json", recordCount: summary.sampleCount),
            try prepared(csvURL, path: "data/location.csv", role: "location-csv", contentType: "text/csv", recordCount: summary.sampleCount),
            try prepared(geoURL, path: "data/location.geojson", role: "location-geojson", contentType: "application/geo+json", recordCount: summary.sampleCount)
        ]
    }

    // MARK: Orientation

    private static func writeOrientationFiles(
        captureId: UUID,
        log: CaptureTelemetryLog,
        inside: (Date) -> Bool,
        headingCount: Int,
        orientationCount: Int,
        summary: OrientationSummary,
        outputDirectory: URL
    ) throws -> [PreparedCaptureFile] {
        let jsonURL = outputDirectory.appendingPathComponent("orientation.json")
        let orientationCSVURL = outputDirectory.appendingPathComponent("orientation.csv")
        let headingCSVURL = outputDirectory.appendingPathComponent("heading.csv")
        let jsonWriter = try StreamingTextWriter(url: jsonURL)
        let orientationWriter = try StreamingTextWriter(url: orientationCSVURL)
        let headingWriter: StreamingTextWriter? = headingCount > 0 ? try StreamingTextWriter(url: headingCSVURL) : nil
        defer { try? jsonWriter.close(); try? orientationWriter.close(); try? headingWriter?.close() }
        let headingEncoder = DateCoding.makeEncoder(prettyPrinted: false)
        let orientationEncoder = DateCoding.makeEncoder(prettyPrinted: false)

        try jsonWriter.write("{\"captureId\":\"\(captureId.uuidString)\",\"headingSampleCount\":\(headingCount),\"headingSamples\":[")
        if let headingWriter { try headingWriter.write(CaptureCSV.headingHeader + "\n") }
        var firstHeading = true
        try forEachSample(url: log.headingURL, type: HeadingSample.self) { sample in
            guard inside(sample.timestamp) else { return }
            if !firstHeading { try jsonWriter.write(",") }
            try jsonWriter.write(data: headingEncoder.encode(sample))
            firstHeading = false
            try headingWriter?.write(CaptureCSV.headingRow(sample) + "\n")
        }
        try jsonWriter.write("],\"orientationSampleCount\":\(orientationCount),\"orientationSamples\":[")
        try orientationWriter.write(CaptureCSV.orientationHeader + "\n")
        var firstOrientation = true
        try forEachSample(url: log.orientationURL, type: OrientationSample.self) { sample in
            guard inside(sample.timestamp) else { return }
            if !firstOrientation { try jsonWriter.write(",") }
            try jsonWriter.write(data: orientationEncoder.encode(sample))
            firstOrientation = false
            try orientationWriter.write(CaptureCSV.orientationRow(sample) + "\n")
        }
        try jsonWriter.write("],\"schemaVersion\":1,\"units\":\(orientationUnits)}\n")

        try jsonWriter.close()
        try orientationWriter.close()
        try headingWriter?.close()
        var files = [
            try prepared(jsonURL, path: "data/orientation.json", role: "orientation-json", contentType: "application/json", recordCount: headingCount + orientationCount),
            try prepared(orientationCSVURL, path: "data/orientation.csv", role: "orientation-csv", contentType: "text/csv", recordCount: orientationCount)
        ]
        if let headingWriter {
            _ = headingWriter
            files.append(try prepared(headingCSVURL, path: "data/heading.csv", role: "heading-csv", contentType: "text/csv", recordCount: headingCount))
        }
        return files
    }

    // MARK: Sensors

    private static func writeSensorFiles(
        captureId: UUID,
        log: CaptureTelemetryLog,
        inside: (Date) -> Bool,
        summary: SensorSummary,
        outputDirectory: URL,
        windowStart: Date
    ) throws -> [PreparedCaptureFile] {
        let jsonURL = outputDirectory.appendingPathComponent("sensors.json")
        let csvURL = outputDirectory.appendingPathComponent("sensors.csv")
        let summaryURL = outputDirectory.appendingPathComponent("sensors_summary.json")
        let jsonWriter = try StreamingTextWriter(url: jsonURL)
        let csvWriter = try StreamingTextWriter(url: csvURL)
        defer { try? jsonWriter.close(); try? csvWriter.close() }
        let encoder = DateCoding.makeEncoder(prettyPrinted: false)

        try jsonWriter.write("{\"captureId\":\"\(captureId.uuidString)\",\"count\":\(summary.sampleCount),\"samples\":[")
        try csvWriter.write(CaptureCSV.sensorHeader + "\n")
        var first = true
        try forEachSample(url: log.sensorURL, type: SensorSample.self) { sample in
            guard inside(sample.timestamp) else { return }
            if !first { try jsonWriter.write(",") }
            try jsonWriter.write(data: encoder.encode(sample))
            first = false
            try csvWriter.write(CaptureCSV.sensorRow(sample, captureStart: windowStart) + "\n")
        }
        try jsonWriter.write("],\"schemaVersion\":1,\"units\":\(sensorUnits)}\n")
        let summaryData = try DateCoding.encodeJSON(SensorSummaryDocument(captureId: captureId, summary: summary), prettyPrinted: true)
        try summaryData.write(to: summaryURL, options: .atomic)

        try jsonWriter.close()
        try csvWriter.close()
        return [
            try prepared(jsonURL, path: "data/sensors.json", role: "sensors-json", contentType: "application/json", recordCount: summary.sampleCount),
            try prepared(csvURL, path: "data/sensors.csv", role: "sensors-csv", contentType: "text/csv", recordCount: summary.sampleCount),
            try prepared(summaryURL, path: "data/sensors_summary.json", role: "sensors-summary", contentType: "application/json", recordCount: summary.sampleCount)
        ]
    }


    // MARK: Estimated velocity

    /// Writes the optional, GPS-independent speed dataset. It is intentionally separate from
    /// location.csv (which is the only home of GPS speed) and from the 20 Hz motion samples.
    private static func writeEstimatedVelocityFiles(
        captureId: UUID,
        log: CaptureTelemetryLog,
        inside: (Date) -> Bool,
        summary: EstimatedVelocitySummary,
        outputDirectory: URL,
        windowStart: Date
    ) throws -> [PreparedCaptureFile] {
        let jsonURL = outputDirectory.appendingPathComponent("estimated_velocity.json")
        let csvURL = outputDirectory.appendingPathComponent("estimated_velocity.csv")
        let summaryURL = outputDirectory.appendingPathComponent("estimated_velocity_summary.json")
        let jsonWriter = try StreamingTextWriter(url: jsonURL)
        let csvWriter = try StreamingTextWriter(url: csvURL)
        defer { try? jsonWriter.close(); try? csvWriter.close() }
        let encoder = DateCoding.makeEncoder(prettyPrinted: false)

        try jsonWriter.write("{\"captureId\":\"\(captureId.uuidString)\",\"count\":\(summary.sampleCount),\"samples\":[")
        try csvWriter.write(CaptureCSV.estimatedVelocityHeader + "\n")
        var first = true
        try forEachSample(url: log.estimatedVelocityURL, type: EstimatedVelocitySample.self) { sample in
            guard inside(sample.timestamp) else { return }
            if !first { try jsonWriter.write(",") }
            try jsonWriter.write(data: encoder.encode(sample))
            first = false
            try csvWriter.write(CaptureCSV.estimatedVelocityRow(sample, captureStart: windowStart) + "\n")
        }
        try jsonWriter.write("],\"schemaVersion\":1,\"units\":\(estimatedVelocityUnits)}\n")
        let summaryData = try DateCoding.encodeJSON(EstimatedVelocitySummaryDocument(captureId: captureId, summary: summary), prettyPrinted: true)
        try summaryData.write(to: summaryURL, options: .atomic)
        try jsonWriter.close()
        try csvWriter.close()
        return [
            try prepared(jsonURL, path: "data/estimated_velocity.json", role: "estimated-velocity-json", contentType: "application/json", recordCount: summary.sampleCount),
            try prepared(csvURL, path: "data/estimated_velocity.csv", role: "estimated-velocity-csv", contentType: "text/csv", recordCount: summary.sampleCount),
            try prepared(summaryURL, path: "data/estimated_velocity_summary.json", role: "estimated-velocity-summary", contentType: "application/json", recordCount: summary.sampleCount)
        ]
    }

    private static func prepared(_ url: URL, path: String, role: String, contentType: String, recordCount: Int?) throws -> PreparedCaptureFile {
        let digest = try FileDigestReader.compute(fileURL: url)
        return PreparedCaptureFile(path: path, role: role, contentType: contentType, recordCount: recordCount, digest: digest, fileURL: url)
    }
}
