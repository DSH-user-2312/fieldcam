import Foundation

// MARK: - CSV

public enum CaptureCSV {
    public static let locationHeader = "timestamp_iso,timestamp_unix,latitude_deg,longitude_deg,altitude_m,horizontal_accuracy_m,vertical_accuracy_m,speed_mps,course_deg,floor"
    public static let headingHeader = "timestamp_iso,timestamp_unix,true_heading_deg,magnetic_heading_deg,accuracy_deg"
    public static let orientationHeader = "timestamp_iso,timestamp_unix,roll_deg,pitch_deg,yaw_deg,true_heading_deg,magnetic_heading_deg,heading_accuracy_deg,posture"
    public static let sensorHeader = "timestamp_iso,timestamp_unix,elapsed_s,user_accel_x_g,user_accel_y_g,user_accel_z_g,gravity_x_g,gravity_y_g,gravity_z_g,gyro_x_rad_s,gyro_y_rad_s,gyro_z_rad_s,mag_x_uT,mag_y_uT,mag_z_uT,mag_accuracy,attitude_roll_deg,attitude_pitch_deg,attitude_yaw_deg,pressure_hPa,relative_altitude_m"
    public static let estimatedVelocityHeader = "timestamp_iso,timestamp_unix,elapsed_s,speed_mps,velocity_x_mps,velocity_y_mps,velocity_z_mps,direction_deg,source,quality,steps,distance_m,step_frequency_hz"

    public static func locationRow(_ s: LocationSample) -> String {
        [
            DateCoding.iso8601String(from: s.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(s.timestamp), decimals: 3),
            NumberText.fixed(s.latitude, decimals: 7),
            NumberText.fixed(s.longitude, decimals: 7),
            NumberText.fixed(s.altitude, decimals: 2),
            NumberText.fixed(s.horizontalAccuracy, decimals: 2),
            NumberText.fixed(s.verticalAccuracy, decimals: 2),
            NumberText.fixed(s.speed, decimals: 3),
            NumberText.fixed(s.course, decimals: 2),
            NumberText.int(s.floor)
        ].joined(separator: ",")
    }

    public static func locationCSV(_ samples: [LocationSample]) -> Data {
        var lines = [locationHeader]
        lines.reserveCapacity(samples.count + 1)
        for s in samples { lines.append(locationRow(s)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static func headingRow(_ s: HeadingSample) -> String {
        [
            DateCoding.iso8601String(from: s.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(s.timestamp), decimals: 3),
            NumberText.optional(s.trueHeading, decimals: 2),
            NumberText.fixed(s.magneticHeading, decimals: 2),
            NumberText.fixed(s.accuracy, decimals: 2)
        ].joined(separator: ",")
    }

    public static func headingCSV(_ samples: [HeadingSample]) -> Data {
        var lines = [headingHeader]
        lines.reserveCapacity(samples.count + 1)
        for s in samples { lines.append(headingRow(s)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static func orientationRow(_ s: OrientationSample) -> String {
        [
            DateCoding.iso8601String(from: s.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(s.timestamp), decimals: 3),
            NumberText.fixed(s.rollDegrees, decimals: 3),
            NumberText.fixed(s.pitchDegrees, decimals: 3),
            NumberText.fixed(s.yawDegrees, decimals: 2),
            NumberText.optional(s.trueHeadingDegrees, decimals: 2),
            NumberText.optional(s.magneticHeadingDegrees, decimals: 2),
            NumberText.optional(s.headingAccuracyDegrees, decimals: 2),
            s.posture.rawValue
        ].joined(separator: ",")
    }

    public static func orientationCSV(_ samples: [OrientationSample]) -> Data {
        var lines = [orientationHeader]
        lines.reserveCapacity(samples.count + 1)
        for s in samples { lines.append(orientationRow(s)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static func headingOrientationCSV(headings: [HeadingSample], orientations: [OrientationSample]) -> Data {
        if !headings.isEmpty { return headingCSV(headings) }
        let synthetic = orientations.map { o in
            HeadingSample(
                timestamp: o.timestamp,
                trueHeading: o.trueHeadingDegrees,
                magneticHeading: o.magneticHeadingDegrees ?? o.yawDegrees,
                accuracy: o.headingAccuracyDegrees ?? -1
            )
        }
        return headingCSV(synthetic)
    }

    public static func sensorRow(_ s: SensorSample, captureStart: Date) -> String {
        [
            DateCoding.iso8601String(from: s.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(s.timestamp), decimals: 3),
            NumberText.fixed(s.timestamp.timeIntervalSince(captureStart), decimals: 3),
            NumberText.fixed(s.userAccelerationXG, decimals: 5),
            NumberText.fixed(s.userAccelerationYG, decimals: 5),
            NumberText.fixed(s.userAccelerationZG, decimals: 5),
            NumberText.fixed(s.gravityXG, decimals: 5),
            NumberText.fixed(s.gravityYG, decimals: 5),
            NumberText.fixed(s.gravityZG, decimals: 5),
            NumberText.fixed(s.rotationRateXRadS, decimals: 5),
            NumberText.fixed(s.rotationRateYRadS, decimals: 5),
            NumberText.fixed(s.rotationRateZRadS, decimals: 5),
            NumberText.fixed(s.magneticFieldXMicrotesla, decimals: 3),
            NumberText.fixed(s.magneticFieldYMicrotesla, decimals: 3),
            NumberText.fixed(s.magneticFieldZMicrotesla, decimals: 3),
            String(s.magneticFieldAccuracy),
            NumberText.fixed(s.attitudeRollDegrees, decimals: 3),
            NumberText.fixed(s.attitudePitchDegrees, decimals: 3),
            NumberText.fixed(s.attitudeYawDegrees, decimals: 3),
            NumberText.optional(s.pressureHectopascals, decimals: 3),
            NumberText.optional(s.relativeAltitudeMeters, decimals: 3)
        ].joined(separator: ",")
    }

    public static func sensorCSV(_ samples: [SensorSample], captureStart: Date) -> Data {
        var lines = [sensorHeader]
        lines.reserveCapacity(samples.count + 1)
        for s in samples { lines.append(sensorRow(s, captureStart: captureStart)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// GPS-independent estimated speed. Components/direction are blank when the source does not
    /// provide them; this is NOT a replacement for location.csv's GPS speed column.
    public static func estimatedVelocityRow(_ s: EstimatedVelocitySample, captureStart: Date) -> String {
        [
            DateCoding.iso8601String(from: s.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(s.timestamp), decimals: 3),
            NumberText.fixed(s.timestamp.timeIntervalSince(captureStart), decimals: 3),
            NumberText.fixed(s.speedMetersPerSecond, decimals: 3),
            NumberText.optional(s.velocityXMetersPerSecond, decimals: 3),
            NumberText.optional(s.velocityYMetersPerSecond, decimals: 3),
            NumberText.optional(s.velocityZMetersPerSecond, decimals: 3),
            NumberText.optional(s.directionDegrees, decimals: 2),
            s.source.rawValue,
            s.quality.rawValue,
            NumberText.int(s.steps),
            NumberText.optional(s.distanceMeters, decimals: 3),
            NumberText.optional(s.stepFrequencyHz, decimals: 3)
        ].joined(separator: ",")
    }

    public static func estimatedVelocityCSV(_ samples: [EstimatedVelocitySample], captureStart: Date) -> Data {
        var lines = [estimatedVelocityHeader]
        lines.reserveCapacity(samples.count + 1)
        for s in samples { lines.append(estimatedVelocityRow(s, captureStart: captureStart)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}

// MARK: - JSON documents

public struct LocationDataDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var captureId: UUID
    public var count: Int
    public var coordinateSystem: String = "WGS84"
    public var units: [String: String] = [
        "latitude": "degrees", "longitude": "degrees", "altitude": "meters", "speed": "m/s",
        "course": "degrees clockwise from true north", "horizontalAccuracy": "meters", "verticalAccuracy": "meters"
    ]
    public var samples: [LocationSample]

    public init(captureId: UUID, samples: [LocationSample]) {
        self.captureId = captureId
        self.count = samples.count
        self.samples = samples
    }
}

public struct OrientationDataDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var captureId: UUID
    public var headingSampleCount: Int
    public var orientationSampleCount: Int
    public var units: [String: String] = [
        "roll": "degrees", "pitch": "degrees", "yaw": "degrees (0..<360)", "heading": "degrees clockwise from north"
    ]
    public var headingSamples: [HeadingSample]
    public var orientationSamples: [OrientationSample]

    public init(captureId: UUID, headingSamples: [HeadingSample], orientationSamples: [OrientationSample]) {
        self.captureId = captureId
        self.headingSampleCount = headingSamples.count
        self.orientationSampleCount = orientationSamples.count
        self.headingSamples = headingSamples
        self.orientationSamples = orientationSamples
    }
}

public struct SensorDataDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var captureId: UUID
    public var count: Int
    public var units: [String: String] = [
        "userAcceleration": "g (1 g = 9.80665 m/s^2)", "gravity": "g", "rotationRate": "rad/s",
        "magneticField": "microtesla", "attitude": "degrees", "pressure": "hPa", "relativeAltitude": "meters"
    ]
    public var samples: [SensorSample]

    public init(captureId: UUID, samples: [SensorSample]) {
        self.captureId = captureId
        self.count = samples.count
        self.samples = samples
    }
}

public struct SensorSummaryDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var captureId: UUID
    public var units: [String: String] = [
        "userAcceleration": "g (1 g = 9.80665 m/s^2)", "gravity": "g", "rotationRate": "rad/s",
        "magneticField": "microtesla", "attitude": "degrees", "pressure": "hPa", "relativeAltitude": "meters", "sampleRate": "Hz"
    ]
    public var summary: SensorSummary

    public init(captureId: UUID, summary: SensorSummary) {
        self.captureId = captureId
        self.summary = summary
    }
}

public struct EstimatedVelocityDataDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var captureId: UUID
    public var count: Int
    public var units: [String: String] = [
        "timestamp": "ISO-8601 UTC", "elapsed": "seconds since window start", "speed": "m/s (estimated magnitude)",
        "velocityX": "m/s", "velocityY": "m/s", "velocityZ": "m/s",
        "direction": "degrees clockwise from true north", "distance": "metres", "stepFrequency": "steps/s"
    ]
    public var samples: [EstimatedVelocitySample]

    public init(captureId: UUID, samples: [EstimatedVelocitySample]) {
        self.captureId = captureId
        self.count = samples.count
        self.samples = samples
    }
}

public struct EstimatedVelocitySummaryDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var captureId: UUID
    public var summary: EstimatedVelocitySummary

    public init(captureId: UUID, summary: EstimatedVelocitySummary) {
        self.captureId = captureId
        self.summary = summary
    }
}

public enum LocationGeoJSON {
    /// GeoJSON FeatureCollection: optional travel LineString plus one Point feature per sample with telemetry properties.
    public static func data(captureId: UUID, samples: [LocationSample]) throws -> Data {
        var features: [[String: Any]] = []

        if samples.count >= 2 {
            let coordinates: [[Double]] = samples.map { [$0.longitude, $0.latitude, $0.altitude] }
            features.append([
                "type": "Feature",
                "properties": [
                    "kind": "track",
                    "captureId": captureId.uuidString,
                    "pointCount": samples.count,
                    "startTime": DateCoding.iso8601String(from: samples[0].timestamp),
                    "endTime": DateCoding.iso8601String(from: samples[samples.count - 1].timestamp)
                ],
                "geometry": [
                    "type": "LineString",
                    "coordinates": coordinates
                ]
            ])
        }

        for s in samples {
            var properties: [String: Any] = [
                "kind": "sample",
                "captureId": captureId.uuidString,
                "timestamp": DateCoding.iso8601String(from: s.timestamp),
                "altitudeMeters": s.altitude,
                "horizontalAccuracyMeters": s.horizontalAccuracy,
                "verticalAccuracyMeters": s.verticalAccuracy,
                "speedMetersPerSecond": s.speed,
                "courseDegrees": s.course
            ]
            if let floor = s.floor { properties["floor"] = floor }
            features.append([
                "type": "Feature",
                "properties": properties,
                "geometry": [
                    "type": "Point",
                    "coordinates": [s.longitude, s.latitude, s.altitude]
                ]
            ])
        }

        let root: [String: Any] = [
            "type": "FeatureCollection",
            "name": "FieldCam location \(captureId.uuidString)",
            "features": features
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

// MARK: - Summaries

public enum CaptureSummaryBuilder {
    public static func locationSummary(_ samples: [LocationSample]) -> LocationSummary? {
        guard let first = samples.first, let last = samples.last else { return nil }
        var distance = 0.0
        var maxSpeed = 0.0
        var speedSum = 0.0
        var speedCount = 0
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude

        for (index, sample) in samples.enumerated() {
            minLat = min(minLat, sample.latitude)
            maxLat = max(maxLat, sample.latitude)
            minLon = min(minLon, sample.longitude)
            maxLon = max(maxLon, sample.longitude)
            if sample.speed >= 0 {
                maxSpeed = max(maxSpeed, sample.speed)
                speedSum += sample.speed
                speedCount += 1
            }
            if index > 0 {
                distance += haversineMeters(samples[index - 1], sample)
            }
        }

        return LocationSummary(
            sampleCount: samples.count,
            distanceMeters: distance,
            start: first,
            end: last,
            minLatitude: minLat,
            maxLatitude: maxLat,
            minLongitude: minLon,
            maxLongitude: maxLon,
            maxSpeedMetersPerSecond: maxSpeed,
            meanSpeedMetersPerSecond: speedCount > 0 ? speedSum / Double(speedCount) : 0
        )
    }

    public static func orientationSummary(headings: [HeadingSample], orientations: [OrientationSample]) -> OrientationSummary? {
        guard !headings.isEmpty || !orientations.isEmpty else { return nil }

        // Prefer CoreLocation heading samples; fall back to heading fields embedded in orientation samples.
        var headingValues: [(Date, Double)] = []
        if !headings.isEmpty {
            for h in headings {
                if let trueHeading = h.trueHeading {
                    headingValues.append((h.timestamp, trueHeading))
                } else if h.magneticHeading >= 0 {
                    headingValues.append((h.timestamp, h.magneticHeading))
                }
            }
        } else {
            for o in orientations {
                if let trueHeading = o.trueHeadingDegrees {
                    headingValues.append((o.timestamp, trueHeading))
                } else if let magnetic = o.magneticHeadingDegrees {
                    headingValues.append((o.timestamp, magnetic))
                }
            }
        }
        headingValues.sort { $0.0 < $1.0 }

        var headingTravel = 0.0
        var previous: Double?
        for (_, value) in headingValues {
            let normalized = normalizeHeading(value)
            if let prev = previous {
                headingTravel += abs(shortestDelta(from: prev, to: normalized))
            }
            previous = normalized
        }

        let rolls = orientations.map { $0.rollDegrees }
        let pitches = orientations.map { $0.pitchDegrees }
        var postureCounts: [DevicePosture: Int] = [:]
        for o in orientations {
            if o.posture != .unknown { postureCounts[o.posture, default: 0] += 1 }
        }
        let dominant = postureCounts.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key.rawValue > rhs.key.rawValue }
            return lhs.value < rhs.value
        }?.key ?? .unknown

        let headingNormalized = headingValues.map { normalizeHeading($0.1) }
        return OrientationSummary(
            orientationSampleCount: orientations.count,
            headingSampleCount: headings.count,
            startHeadingDegrees: headingNormalized.first,
            endHeadingDegrees: headingNormalized.last,
            minHeadingDegrees: headingNormalized.min(),
            maxHeadingDegrees: headingNormalized.max(),
            headingTravelDegrees: headingTravel,
            rollMeanDegrees: rolls.isEmpty ? 0 : rolls.reduce(0, +) / Double(rolls.count),
            pitchMeanDegrees: pitches.isEmpty ? 0 : pitches.reduce(0, +) / Double(pitches.count),
            rollPeakToPeakDegrees: rolls.isEmpty ? 0 : (rolls.max()! - rolls.min()!),
            pitchPeakToPeakDegrees: pitches.isEmpty ? 0 : (pitches.max()! - pitches.min()!),
            dominantPosture: dominant
        )
    }

    public static func sensorSummary(_ samples: [SensorSample]) -> SensorSummary? {
        guard !samples.isEmpty else { return nil }
        let duration = max(0, (samples.last?.timestamp.timeIntervalSince1970 ?? 0) - (samples.first?.timestamp.timeIntervalSince1970 ?? 0))
        let accelMag = samples.map { $0.userAccelerationMagnitudeG }
        let rotMag = samples.map { $0.rotationRateMagnitudeRadS }
        let fieldMag = samples.map { $0.magneticFieldMagnitudeMicrotesla }

        return SensorSummary(
            sampleCount: samples.count,
            durationSeconds: duration,
            effectiveSampleRateHz: duration > 0 ? Double(max(0, samples.count - 1)) / duration : 0,
            userAccelerationXG: ChannelStats(values: samples.map { $0.userAccelerationXG }),
            userAccelerationYG: ChannelStats(values: samples.map { $0.userAccelerationYG }),
            userAccelerationZG: ChannelStats(values: samples.map { $0.userAccelerationZG }),
            gravityXG: ChannelStats(values: samples.map { $0.gravityXG }),
            gravityYG: ChannelStats(values: samples.map { $0.gravityYG }),
            gravityZG: ChannelStats(values: samples.map { $0.gravityZG }),
            rotationRateXRadS: ChannelStats(values: samples.map { $0.rotationRateXRadS }),
            rotationRateYRadS: ChannelStats(values: samples.map { $0.rotationRateYRadS }),
            rotationRateZRadS: ChannelStats(values: samples.map { $0.rotationRateZRadS }),
            magneticFieldXMicrotesla: ChannelStats(values: samples.map { $0.magneticFieldXMicrotesla }),
            magneticFieldYMicrotesla: ChannelStats(values: samples.map { $0.magneticFieldYMicrotesla }),
            magneticFieldZMicrotesla: ChannelStats(values: samples.map { $0.magneticFieldZMicrotesla }),
            accelerationMagnitudePeakG: accelMag.max() ?? 0,
            accelerationMagnitudeRMSG: sqrt(accelMag.reduce(0) { $0 + $1 * $1 } / Double(accelMag.count)),
            rotationRateMagnitudePeakRadS: rotMag.max() ?? 0,
            rotationRateMagnitudeRMSRadS: sqrt(rotMag.reduce(0) { $0 + $1 * $1 } / Double(rotMag.count)),
            magneticFieldMagnitudeMeanMicrotesla: fieldMag.reduce(0, +) / Double(fieldMag.count),
            pressureHectopascals: ChannelStats(values: samples.compactMap { $0.pressureHectopascals }),
            relativeAltitudeMeters: ChannelStats(values: samples.compactMap { $0.relativeAltitudeMeters })
        )
    }

    /// Summary of the GPS-independent estimated velocity. Never mixed with location/GPS speed.
    public static func estimatedVelocitySummary(_ samples: [EstimatedVelocitySample]) -> EstimatedVelocitySummary? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let speeds = samples.map { $0.speedMetersPerSecond }.filter { $0.isFinite }
        guard !speeds.isEmpty else { return nil }
        let duration = max(0, last.timestamp.timeIntervalSince(first.timestamp))
        return EstimatedVelocitySummary(
            sampleCount: samples.count,
            durationSeconds: duration,
            startTime: first.timestamp,
            endTime: last.timestamp,
            minSpeedMetersPerSecond: speeds.min() ?? 0,
            meanSpeedMetersPerSecond: speeds.reduce(0, +) / Double(speeds.count),
            maxSpeedMetersPerSecond: speeds.max() ?? 0,
            source: first.source,
            quality: first.quality
        )
    }

    public static func summary(
        locations: [LocationSample],
        headings: [HeadingSample],
        orientations: [OrientationSample],
        sensors: [SensorSample],
        estimatedVelocities: [EstimatedVelocitySample] = []
    ) -> CaptureDataSummary {
        CaptureDataSummary(
            location: locationSummary(locations),
            orientation: orientationSummary(headings: headings, orientations: orientations),
            sensors: sensorSummary(sensors),
            estimatedVelocity: estimatedVelocitySummary(estimatedVelocities)
        )
    }

    // MARK: Geometry helpers

    public static func normalizeHeading(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    public static func shortestDelta(from: Double, to: Double) -> Double {
        var delta = (to - from).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    public static func haversineMeters(_ a: LocationSample, _ b: LocationSample) -> Double {
        let earthRadius = 6_371_008.8
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let sinLat = sin(dLat / 2)
        let sinLon = sin(dLon / 2)
        let h = sinLat * sinLat + cos(lat1) * cos(lat2) * sinLon * sinLon
        return 2 * earthRadius * atan2(sqrt(h), sqrt(max(0, 1 - h)))
    }
}
