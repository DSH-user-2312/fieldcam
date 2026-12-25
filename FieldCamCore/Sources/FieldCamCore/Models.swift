import Foundation

// MARK: - Enums

public enum CaptureKind: String, Codable, CaseIterable, Sendable {
    case photo
    case video
}

public enum CaptureSource: String, Codable, CaseIterable, Sendable {
    case device
    case simulated
}

/// Physical posture of the phone, derived from gravity / UIDevice orientation.
public enum DevicePosture: String, Codable, CaseIterable, Sendable {
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight
    case faceUp
    case faceDown
    case unknown

    public var displayName: String {
        switch self {
        case .portrait: return "Portrait"
        case .portraitUpsideDown: return "Portrait upside down"
        case .landscapeLeft: return "Landscape left"
        case .landscapeRight: return "Landscape right"
        case .faceUp: return "Face up"
        case .faceDown: return "Face down"
        case .unknown: return "Unknown"
        }
    }
}

public enum SimulationScenario: String, Codable, CaseIterable, Identifiable, Sendable {
    case walk
    case drive
    case still

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .walk: return "Walking loop"
        case .drive: return "City drive"
        case .still: return "Handheld still"
        }
    }

    public var summary: String {
        switch self {
        case .walk: return "2.4 m/s stroll around a 15 m loop, 1.85 Hz gait, compass turns with the path."
        case .drive: return "25 m/s circuit with sustained lateral acceleration and a steady yaw rate."
        case .still: return "Handheld stationary capture with breathing sway and gentle GPS wander."
        }
    }
}

// MARK: - Simulation configuration

/// Configuration for the deterministic sensor feed used by the virtual-device target and tests.
public struct SimulationConfig: Codable, Equatable, Sendable {
    public var scenario: SimulationScenario
    public var seed: UInt64
    public var baseLatitude: Double
    public var baseLongitude: Double
    public var baseAltitudeMeters: Double
    public var sampleRateHz: Double
    public var noiseScale: Double

    public init(
        scenario: SimulationScenario = .walk,
        seed: UInt64 = 20261220,
        baseLatitude: Double = 10.7769,
        baseLongitude: Double = 106.7009,
        baseAltitudeMeters: Double = 12.0,
        sampleRateHz: Double = 20.0,
        noiseScale: Double = 1.0
    ) {
        self.scenario = scenario
        self.seed = seed
        self.baseLatitude = baseLatitude
        self.baseLongitude = baseLongitude
        self.baseAltitudeMeters = baseAltitudeMeters
        self.sampleRateHz = sampleRateHz
        self.noiseScale = noiseScale
    }
}

// MARK: - Capture options

/// Feature toggles for a capture. `videoEnabled == false` is the default camera (Photo) mode.
public struct CaptureOptions: Codable, Equatable, Sendable {
    public var recordLocation: Bool
    public var recordOrientation: Bool
    public var recordSensors: Bool
    public var videoEnabled: Bool
    public var sensorSampleRateHz: Double
    public var preRollSeconds: Double
    public var postRollSeconds: Double
    /// Optional LiDAR depth stream; absent in older archives, which decode as false.
    public var recordLiDARDepth: Bool

    public init(
        recordLocation: Bool = true,
        recordOrientation: Bool = true,
        recordSensors: Bool = true,
        videoEnabled: Bool = false,
        sensorSampleRateHz: Double = 20,
        preRollSeconds: Double = 1.5,
        postRollSeconds: Double = 0.35,
        recordLiDARDepth: Bool = false
    ) {
        self.recordLocation = recordLocation
        self.recordOrientation = recordOrientation
        self.recordSensors = recordSensors
        self.videoEnabled = videoEnabled
        self.sensorSampleRateHz = sensorSampleRateHz
        self.preRollSeconds = preRollSeconds
        self.postRollSeconds = postRollSeconds
        self.recordLiDARDepth = recordLiDARDepth
    }

    private enum CodingKeys: String, CodingKey {
        case recordLocation, recordOrientation, recordSensors, videoEnabled
        case sensorSampleRateHz, preRollSeconds, postRollSeconds, recordLiDARDepth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recordLocation = try c.decodeIfPresent(Bool.self, forKey: .recordLocation) ?? true
        recordOrientation = try c.decodeIfPresent(Bool.self, forKey: .recordOrientation) ?? true
        recordSensors = try c.decodeIfPresent(Bool.self, forKey: .recordSensors) ?? true
        videoEnabled = try c.decodeIfPresent(Bool.self, forKey: .videoEnabled) ?? false
        sensorSampleRateHz = try c.decodeIfPresent(Double.self, forKey: .sensorSampleRateHz) ?? 20
        preRollSeconds = try c.decodeIfPresent(Double.self, forKey: .preRollSeconds) ?? 1.5
        postRollSeconds = try c.decodeIfPresent(Double.self, forKey: .postRollSeconds) ?? 0.35
        recordLiDARDepth = try c.decodeIfPresent(Bool.self, forKey: .recordLiDARDepth) ?? false
    }

    /// Photo mode, every data recorder on, recording starts off.
    public static let `default` = CaptureOptions()

    public var kind: CaptureKind { videoEnabled ? .video : .photo }
}

// MARK: - Samples

public struct LocationSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    /// WGS-84 latitude in degrees.
    public var latitude: Double
    /// WGS-84 longitude in degrees.
    public var longitude: Double
    /// Altitude above sea level in meters.
    public var altitude: Double
    /// Horizontal accuracy radius in meters (negative means invalid).
    public var horizontalAccuracy: Double
    /// Vertical accuracy in meters (negative means invalid).
    public var verticalAccuracy: Double
    /// Instantaneous speed in meters per second (negative means invalid).
    public var speed: Double
    /// Course over ground in degrees clockwise from true north (negative means invalid).
    public var course: Double
    public var floor: Int?

    public init(
        timestamp: Date,
        latitude: Double,
        longitude: Double,
        altitude: Double,
        horizontalAccuracy: Double,
        verticalAccuracy: Double,
        speed: Double,
        course: Double,
        floor: Int? = nil
    ) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
        self.speed = speed
        self.course = course
        self.floor = floor
    }
}

public struct HeadingSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    /// Degrees clockwise from true north, if magnetic declination is available.
    public var trueHeading: Double?
    /// Degrees clockwise from magnetic north.
    public var magneticHeading: Double
    /// Heading accuracy in degrees (negative means invalid).
    public var accuracy: Double

    public init(timestamp: Date, trueHeading: Double?, magneticHeading: Double, accuracy: Double) {
        self.timestamp = timestamp
        self.trueHeading = trueHeading
        self.magneticHeading = magneticHeading
        self.accuracy = accuracy
    }
}

/// Combined orientation / bearing time series. Angles are in degrees.
public struct OrientationSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var rollDegrees: Double
    public var pitchDegrees: Double
    /// Yaw in the attitude reference frame, normalized to 0..<360.
    public var yawDegrees: Double
    public var trueHeadingDegrees: Double?
    public var magneticHeadingDegrees: Double?
    public var headingAccuracyDegrees: Double?
    public var posture: DevicePosture

    public init(
        timestamp: Date,
        rollDegrees: Double,
        pitchDegrees: Double,
        yawDegrees: Double,
        trueHeadingDegrees: Double?,
        magneticHeadingDegrees: Double?,
        headingAccuracyDegrees: Double?,
        posture: DevicePosture
    ) {
        self.timestamp = timestamp
        self.rollDegrees = rollDegrees
        self.pitchDegrees = pitchDegrees
        self.yawDegrees = yawDegrees
        self.trueHeadingDegrees = trueHeadingDegrees
        self.magneticHeadingDegrees = magneticHeadingDegrees
        self.headingAccuracyDegrees = headingAccuracyDegrees
        self.posture = posture
    }
}

/// One motion sensor frame. Units are encoded in property names so the raw JSON and CSV are self-describing.
public struct SensorSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    // User acceleration (gravity removed), in g.
    public var userAccelerationXG: Double
    public var userAccelerationYG: Double
    public var userAccelerationZG: Double
    // Gravity vector, in g.
    public var gravityXG: Double
    public var gravityYG: Double
    public var gravityZG: Double
    // Gyroscope rotation rate, in radians per second.
    public var rotationRateXRadS: Double
    public var rotationRateYRadS: Double
    public var rotationRateZRadS: Double
    // Calibrated magnetic field, in microtesla.
    public var magneticFieldXMicrotesla: Double
    public var magneticFieldYMicrotesla: Double
    public var magneticFieldZMicrotesla: Double
    /// CoreMotion calibrated magnetic field accuracy: -1 unknown, 0 low, 1 medium, 2 high.
    public var magneticFieldAccuracy: Int
    // Device attitude, in degrees.
    public var attitudeRollDegrees: Double
    public var attitudePitchDegrees: Double
    public var attitudeYawDegrees: Double
    /// Barometric pressure in hectopascals (millibars), when a barometer is available.
    public var pressureHectopascals: Double?
    /// Relative altitude change since the pressure recorder started, in meters.
    public var relativeAltitudeMeters: Double?

    public init(
        timestamp: Date,
        userAccelerationXG: Double,
        userAccelerationYG: Double,
        userAccelerationZG: Double,
        gravityXG: Double,
        gravityYG: Double,
        gravityZG: Double,
        rotationRateXRadS: Double,
        rotationRateYRadS: Double,
        rotationRateZRadS: Double,
        magneticFieldXMicrotesla: Double,
        magneticFieldYMicrotesla: Double,
        magneticFieldZMicrotesla: Double,
        magneticFieldAccuracy: Int,
        attitudeRollDegrees: Double,
        attitudePitchDegrees: Double,
        attitudeYawDegrees: Double,
        pressureHectopascals: Double? = nil,
        relativeAltitudeMeters: Double? = nil
    ) {
        self.timestamp = timestamp
        self.userAccelerationXG = userAccelerationXG
        self.userAccelerationYG = userAccelerationYG
        self.userAccelerationZG = userAccelerationZG
        self.gravityXG = gravityXG
        self.gravityYG = gravityYG
        self.gravityZG = gravityZG
        self.rotationRateXRadS = rotationRateXRadS
        self.rotationRateYRadS = rotationRateYRadS
        self.rotationRateZRadS = rotationRateZRadS
        self.magneticFieldXMicrotesla = magneticFieldXMicrotesla
        self.magneticFieldYMicrotesla = magneticFieldYMicrotesla
        self.magneticFieldZMicrotesla = magneticFieldZMicrotesla
        self.magneticFieldAccuracy = magneticFieldAccuracy
        self.attitudeRollDegrees = attitudeRollDegrees
        self.attitudePitchDegrees = attitudePitchDegrees
        self.attitudeYawDegrees = attitudeYawDegrees
        self.pressureHectopascals = pressureHectopascals
        self.relativeAltitudeMeters = relativeAltitudeMeters
    }

    public var userAccelerationMagnitudeG: Double {
        sqrt(userAccelerationXG * userAccelerationXG + userAccelerationYG * userAccelerationYG + userAccelerationZG * userAccelerationZG)
    }

    public var rotationRateMagnitudeRadS: Double {
        sqrt(rotationRateXRadS * rotationRateXRadS + rotationRateYRadS * rotationRateYRadS + rotationRateZRadS * rotationRateZRadS)
    }

    public var magneticFieldMagnitudeMicrotesla: Double {
        sqrt(
            magneticFieldXMicrotesla * magneticFieldXMicrotesla +
            magneticFieldYMicrotesla * magneticFieldYMicrotesla +
            magneticFieldZMicrotesla * magneticFieldZMicrotesla
        )
    }
}

/// Source of an independent, non-GPS speed estimate. This is deliberately an enum rather
/// than a string so consumers cannot confuse it with the GPS `LocationSample.speed` field.
public enum EstimatedVelocitySource: String, Codable, CaseIterable, Sendable {
    /// Apple Core Motion pedometer: step/distance-derived walking or running speed.
    case coreMotionPedometer = "core_motion_pedometer"

    public var displayName: String {
        switch self {
        case .coreMotionPedometer: return "Core Motion pedometer"
        }
    }
}

/// Qualitative reliability of an estimated-velocity sample. The pedometer exposes distance and
/// pace but no accuracy score, so FieldCam labels the result as a coarse estimate.
public enum EstimatedVelocityQuality: String, Codable, CaseIterable, Sendable {
    case coarse

    public var displayName: String {
        switch self {
        case .coarse: return "Coarse estimate"
        }
    }
}

/// One independently estimated velocity sample. `speedMetersPerSecond` is the only value this
/// pedometer-backed source provides; per-axis components and direction are optional because a
/// step-derived speed has no reliable 3-D vector or movement direction.
///
/// This dataset is separate from `LocationSample.speed` and never overwrites GPS data.
public struct EstimatedVelocitySample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var speedMetersPerSecond: Double
    public var velocityXMetersPerSecond: Double?
    public var velocityYMetersPerSecond: Double?
    public var velocityZMetersPerSecond: Double?
    /// Degrees clockwise from true north, when the source can supply a movement direction.
    public var directionDegrees: Double?
    public var source: EstimatedVelocitySource
    public var quality: EstimatedVelocityQuality
    /// Cumulative step count reported by the pedometer, when available.
    public var steps: Int?
    /// Cumulative pedometer distance in metres since updates started, when available.
    public var distanceMeters: Double?
    /// Steps per second over the sample interval, when derivable.
    public var stepFrequencyHz: Double?

    public init(
        timestamp: Date,
        speedMetersPerSecond: Double,
        velocityXMetersPerSecond: Double? = nil,
        velocityYMetersPerSecond: Double? = nil,
        velocityZMetersPerSecond: Double? = nil,
        directionDegrees: Double? = nil,
        source: EstimatedVelocitySource,
        quality: EstimatedVelocityQuality,
        steps: Int? = nil,
        distanceMeters: Double? = nil,
        stepFrequencyHz: Double? = nil
    ) {
        self.timestamp = timestamp
        self.speedMetersPerSecond = speedMetersPerSecond
        self.velocityXMetersPerSecond = velocityXMetersPerSecond
        self.velocityYMetersPerSecond = velocityYMetersPerSecond
        self.velocityZMetersPerSecond = velocityZMetersPerSecond
        self.directionDegrees = directionDegrees
        self.source = source
        self.quality = quality
        self.steps = steps
        self.distanceMeters = distanceMeters
        self.stepFrequencyHz = stepFrequencyHz
    }
}

/// Aggregate of the separate estimated-velocity dataset. GPS speed summaries stay in LocationSummary.
public struct EstimatedVelocitySummary: Codable, Equatable, Sendable {
    public var sampleCount: Int
    public var durationSeconds: Double
    public var startTime: Date
    public var endTime: Date
    public var minSpeedMetersPerSecond: Double
    public var meanSpeedMetersPerSecond: Double
    public var maxSpeedMetersPerSecond: Double
    public var source: EstimatedVelocitySource
    public var quality: EstimatedVelocityQuality

    public init(
        sampleCount: Int,
        durationSeconds: Double,
        startTime: Date,
        endTime: Date,
        minSpeedMetersPerSecond: Double,
        meanSpeedMetersPerSecond: Double,
        maxSpeedMetersPerSecond: Double,
        source: EstimatedVelocitySource,
        quality: EstimatedVelocityQuality
    ) {
        self.sampleCount = sampleCount
        self.durationSeconds = durationSeconds
        self.startTime = startTime
        self.endTime = endTime
        self.minSpeedMetersPerSecond = minSpeedMetersPerSecond
        self.meanSpeedMetersPerSecond = meanSpeedMetersPerSecond
        self.maxSpeedMetersPerSecond = maxSpeedMetersPerSecond
        self.source = source
        self.quality = quality
    }
}

/// Latest values for live HUD display.
public struct SensorSnapshot: Equatable, Sendable {
    public var location: LocationSample?
    public var heading: HeadingSample?
    public var orientation: OrientationSample?
    public var motion: SensorSample?
    public var pressureHectopascals: Double?
    public var relativeAltitudeMeters: Double?

    public init(
        location: LocationSample? = nil,
        heading: HeadingSample? = nil,
        orientation: OrientationSample? = nil,
        motion: SensorSample? = nil,
        pressureHectopascals: Double? = nil,
        relativeAltitudeMeters: Double? = nil
    ) {
        self.location = location
        self.heading = heading
        self.orientation = orientation
        self.motion = motion
        self.pressureHectopascals = pressureHectopascals
        self.relativeAltitudeMeters = relativeAltitudeMeters
    }
}

/// Samples clipped to a capture window.
public struct CaptureSampleClip: Codable, Equatable, Sendable {
    public var locations: [LocationSample]
    public var headings: [HeadingSample]
    public var orientations: [OrientationSample]
    public var sensors: [SensorSample]
    /// Optional GPS-independent speed estimates. Missing in older archives.
    public var estimatedVelocitySamples: [EstimatedVelocitySample]

    public init(
        locations: [LocationSample] = [],
        headings: [HeadingSample] = [],
        orientations: [OrientationSample] = [],
        sensors: [SensorSample] = [],
        estimatedVelocitySamples: [EstimatedVelocitySample] = []
    ) {
        self.locations = locations
        self.headings = headings
        self.orientations = orientations
        self.sensors = sensors
        self.estimatedVelocitySamples = estimatedVelocitySamples
    }

    private enum CodingKeys: String, CodingKey {
        case locations, headings, orientations, sensors, estimatedVelocitySamples
    }

    /// Older archives do not contain the optional velocity dataset.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        locations = try c.decodeIfPresent([LocationSample].self, forKey: .locations) ?? []
        headings = try c.decodeIfPresent([HeadingSample].self, forKey: .headings) ?? []
        orientations = try c.decodeIfPresent([OrientationSample].self, forKey: .orientations) ?? []
        sensors = try c.decodeIfPresent([SensorSample].self, forKey: .sensors) ?? []
        estimatedVelocitySamples = try c.decodeIfPresent([EstimatedVelocitySample].self, forKey: .estimatedVelocitySamples) ?? []
    }

    public var isEmpty: Bool {
        locations.isEmpty && headings.isEmpty && orientations.isEmpty && sensors.isEmpty && estimatedVelocitySamples.isEmpty
    }
}

// MARK: - Metadata

public struct CaptureWindow: Codable, Equatable, Sendable {
    public var start: Date
    /// When the shutter was pressed. Falls midway for photos, at the start for videos.
    public var shutter: Date
    public var end: Date

    public init(start: Date, shutter: Date, end: Date) {
        self.start = start
        self.shutter = shutter
        self.end = end
    }

    /// Photo windows start at the shutter request and end at whichever is later: the nominal
    /// post-roll or the moment AVFoundation actually delivered the finished photo. Real captures
    /// can take well over the 0.35 s post-roll; any GPS fix that arrives while the photo is being
    /// processed belongs to this capture and must not be discarded by the old shutter-anchored end.
    public static func photo(
        shutter: Date,
        preRollSeconds: TimeInterval,
        postRollSeconds: TimeInterval,
        captureCompletedAt: Date
    ) -> CaptureWindow {
        let start = shutter.addingTimeInterval(-max(0, preRollSeconds))
        let nominalEnd = shutter.addingTimeInterval(max(0, postRollSeconds))
        return CaptureWindow(start: start, shutter: shutter, end: max(nominalEnd, captureCompletedAt))
    }

    public var durationSeconds: Double { max(0, end.timeIntervalSince(start)) }
}

public struct DeviceInfo: Codable, Equatable, Sendable {
    public var model: String
    public var systemName: String
    public var systemVersion: String
    /// App identity captured into every archive (e.g. "FieldCam" or "FieldCam Virtual").
    public var appName: String
    /// The app bundle identifier ("app ID"), e.g. "com.fieldcam.app.virtual".
    public var appId: String
    public var appVersion: String
    public var appBuild: String
    public var localeIdentifier: String
    public var timeZoneIdentifier: String

    public init(
        model: String,
        systemName: String,
        systemVersion: String,
        appVersion: String,
        appBuild: String,
        localeIdentifier: String = Locale.current.identifier,
        timeZoneIdentifier: String = TimeZone.current.identifier,
        appName: String = "FieldCam",
        appId: String = "com.fieldcam.app"
    ) {
        self.model = model
        self.systemName = systemName
        self.systemVersion = systemVersion
        self.appName = appName
        self.appId = appId
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.localeIdentifier = localeIdentifier
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    private enum CodingKeys: String, CodingKey {
        case model, systemName, systemVersion, appName, appId, appVersion, appBuild
        case localeIdentifier, timeZoneIdentifier
    }

    /// Older captures predate app identity fields; decode them with the production defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.model = try container.decode(String.self, forKey: .model)
        self.systemName = try container.decode(String.self, forKey: .systemName)
        self.systemVersion = try container.decode(String.self, forKey: .systemVersion)
        self.appName = try container.decodeIfPresent(String.self, forKey: .appName) ?? "FieldCam"
        self.appId = try container.decodeIfPresent(String.self, forKey: .appId) ?? "com.fieldcam.app"
        self.appVersion = try container.decode(String.self, forKey: .appVersion)
        self.appBuild = try container.decode(String.self, forKey: .appBuild)
        self.localeIdentifier = try container.decode(String.self, forKey: .localeIdentifier)
        self.timeZoneIdentifier = try container.decode(String.self, forKey: .timeZoneIdentifier)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        try container.encode(systemName, forKey: .systemName)
        try container.encode(systemVersion, forKey: .systemVersion)
        try container.encode(appName, forKey: .appName)
        try container.encode(appId, forKey: .appId)
        try container.encode(appVersion, forKey: .appVersion)
        try container.encode(appBuild, forKey: .appBuild)
        try container.encode(localeIdentifier, forKey: .localeIdentifier)
        try container.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
    }

    public static let simulatedLab = DeviceInfo(
        model: "FieldCam Simulator Lab",
        systemName: "Simulated",
        systemVersion: "1.0",
        appVersion: "1.0.0",
        appBuild: "1",
        localeIdentifier: "en_US_POSIX",
        timeZoneIdentifier: "UTC"
    )
}

// MARK: - Archive identity metadata

/// Contents of every capture archive's `metadata.json`: a small identity card for the app
/// and the ZIP itself. `manifest.json` remains the complete technical manifest.
public struct CaptureMetadata: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var app: CaptureMetadataApp
    public var zip: CaptureMetadataZip

    public init(schemaVersion: Int = 1, app: CaptureMetadataApp, zip: CaptureMetadataZip) {
        self.schemaVersion = schemaVersion
        self.app = app
        self.zip = zip
    }
}

public struct CaptureMetadataApp: Codable, Equatable, Sendable {
    public var name: String
    public var id: String
    public var version: String
    public var build: String

    public init(name: String, id: String, version: String, build: String) {
        self.name = name
        self.id = id
        self.version = version
        self.build = build
    }
}

public struct CaptureMetadataZip: Codable, Equatable, Sendable {
    /// The capture / archive UUID; also the stem of `fileName`.
    public var id: UUID
    public var fileName: String
    /// Capture creation time (same value as the manifest's `createdAt`).
    public var capturedAt: Date
    /// When this ZIP archive was built/exported.
    public var exportedAt: Date

    public init(id: UUID, fileName: String, capturedAt: Date, exportedAt: Date) {
        self.id = id
        self.fileName = fileName
        self.capturedAt = capturedAt
        self.exportedAt = exportedAt
    }
}

public struct CameraInfo: Codable, Equatable, Sendable {
    /// "back" or "front".
    public var position: String
/// "wide", "ultraWide", "telephoto", or "simulated".
    public var lens: String
    public var zoomFactor: Double
    /// "auto", "on", or "off".
    public var flashMode: String
    public var hasAudio: Bool?
    public var resolution: String?

    public init(position: String, lens: String, zoomFactor: Double, flashMode: String, hasAudio: Bool? = nil, resolution: String? = nil) {
        self.position = position
        self.lens = lens
        self.zoomFactor = zoomFactor
        self.flashMode = flashMode
        self.hasAudio = hasAudio
        self.resolution = resolution
    }
}

/// Details of synthetic sensor feeds. Present only when source == .simulated.
public struct SimulationInfo: Codable, Equatable, Sendable {
    public var scenario: SimulationScenario
    public var seed: UInt64
    public var sampleRateHz: Double
    public var noiseScale: Double
    public var baseLatitude: Double
    public var baseLongitude: Double
    public var baseAltitudeMeters: Double
    public var generatorVersion: String

    public init(
        scenario: SimulationScenario,
        seed: UInt64,
        sampleRateHz: Double,
        noiseScale: Double,
        baseLatitude: Double,
        baseLongitude: Double,
        baseAltitudeMeters: Double,
        generatorVersion: String = "1.0"
    ) {
        self.scenario = scenario
        self.seed = seed
        self.sampleRateHz = sampleRateHz
        self.noiseScale = noiseScale
        self.baseLatitude = baseLatitude
        self.baseLongitude = baseLongitude
        self.baseAltitudeMeters = baseAltitudeMeters
        self.generatorVersion = generatorVersion
    }
}

public struct MediaInfo: Codable, Equatable, Sendable {
    public var path: String
    public var contentType: String
    public var byteSize: Int
    public var sha256: String
    public var durationSeconds: Double?
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(path: String, contentType: String, byteSize: Int, sha256: String, durationSeconds: Double? = nil, pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.path = path
        self.contentType = contentType
        self.byteSize = byteSize
        self.sha256 = sha256
        self.durationSeconds = durationSeconds
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public struct CaptureFile: Codable, Equatable, Sendable {
    public var path: String
    /// e.g. manifest, media, thumbnail, location-json, location-csv, location-geojson, orientation-json, orientation-csv, sensors-csv, sensors-summary, readme.
    public var role: String
    public var contentType: String
    public var byteSize: Int
    public var sha256: String
    public var recordCount: Int?

    public init(path: String, role: String, contentType: String, byteSize: Int, sha256: String, recordCount: Int? = nil) {
        self.path = path
        self.role = role
        self.contentType = contentType
        self.byteSize = byteSize
        self.sha256 = sha256
        self.recordCount = recordCount
    }
}

// MARK: - Summaries

public struct ChannelStats: Codable, Equatable, Sendable {
    public var count: Int
    public var min: Double
    public var max: Double
    public var mean: Double
    public var rms: Double

    public init(count: Int, min: Double, max: Double, mean: Double, rms: Double) {
        self.count = count
        self.min = min
        self.max = max
        self.mean = mean
        self.rms = rms
    }

    public init(values: [Double]) {
        guard !values.isEmpty else {
            self.init(count: 0, min: 0, max: 0, mean: 0, rms: 0)
            return
        }
        var lo = values[0]
        var hi = values[0]
        var sum = 0.0
        var sumSq = 0.0
        for v in values {
            lo = Swift.min(lo, v)
            hi = Swift.max(hi, v)
            sum += v
            sumSq += v * v
        }
        let n = Double(values.count)
        self.init(count: values.count, min: lo, max: hi, mean: sum / n, rms: sqrt(sumSq / n))
    }
}

public struct SensorSummary: Codable, Equatable, Sendable {
    public var sampleCount: Int
    public var durationSeconds: Double
    public var effectiveSampleRateHz: Double
    public var userAccelerationXG: ChannelStats
    public var userAccelerationYG: ChannelStats
    public var userAccelerationZG: ChannelStats
    public var gravityXG: ChannelStats
    public var gravityYG: ChannelStats
    public var gravityZG: ChannelStats
    public var rotationRateXRadS: ChannelStats
    public var rotationRateYRadS: ChannelStats
    public var rotationRateZRadS: ChannelStats
    public var magneticFieldXMicrotesla: ChannelStats
    public var magneticFieldYMicrotesla: ChannelStats
    public var magneticFieldZMicrotesla: ChannelStats
    public var accelerationMagnitudePeakG: Double
    public var accelerationMagnitudeRMSG: Double
    public var rotationRateMagnitudePeakRadS: Double
    public var rotationRateMagnitudeRMSRadS: Double
    public var magneticFieldMagnitudeMeanMicrotesla: Double
    public var pressureHectopascals: ChannelStats
    public var relativeAltitudeMeters: ChannelStats
}

public struct LocationSummary: Codable, Equatable, Sendable {
    public var sampleCount: Int
    public var distanceMeters: Double
    public var start: LocationSample
    public var end: LocationSample
    public var minLatitude: Double
    public var maxLatitude: Double
    public var minLongitude: Double
    public var maxLongitude: Double
    public var maxSpeedMetersPerSecond: Double
    public var meanSpeedMetersPerSecond: Double
}

public struct OrientationSummary: Codable, Equatable, Sendable {
    public var orientationSampleCount: Int
    public var headingSampleCount: Int
    public var startHeadingDegrees: Double?
    public var endHeadingDegrees: Double?
    public var minHeadingDegrees: Double?
    public var maxHeadingDegrees: Double?
    /// Total absolute heading rotation accumulated by unwrapping the compass, in degrees.
    public var headingTravelDegrees: Double
    public var rollMeanDegrees: Double
    public var pitchMeanDegrees: Double
    public var rollPeakToPeakDegrees: Double
    public var pitchPeakToPeakDegrees: Double
    public var dominantPosture: DevicePosture
}

public struct CaptureDataSummary: Codable, Equatable, Sendable {
    public var location: LocationSummary?
    public var orientation: OrientationSummary?
    public var sensors: SensorSummary?
    /// Independent, non-GPS speed estimates. Kept distinct from the GPS `location` summary.
    public var estimatedVelocity: EstimatedVelocitySummary?

    public init(
        location: LocationSummary? = nil,
        orientation: OrientationSummary? = nil,
        sensors: SensorSummary? = nil,
        estimatedVelocity: EstimatedVelocitySummary? = nil
    ) {
        self.location = location
        self.orientation = orientation
        self.sensors = sensors
        self.estimatedVelocity = estimatedVelocity
    }
}

// MARK: - Manifest, draft, record

public struct CaptureManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var generator: String
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var kind: CaptureKind
    public var source: CaptureSource
    public var options: CaptureOptions
    public var window: CaptureWindow
    public var device: DeviceInfo
    public var camera: CameraInfo?
    public var simulation: SimulationInfo?
    public var notes: String?
    public var media: MediaInfo
    public var thumbnail: CaptureFile?
    public var files: [CaptureFile]
    public var summary: CaptureDataSummary
}

/// Compact record kept in the library index and in "export all" catalogs.
public struct CaptureRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var kind: CaptureKind
    public var source: CaptureSource
    public var durationSeconds: Double
    public var sampleCounts: CaptureSampleCounts
    public var zipFileName: String
    public var zipByteSize: Int64
    public var mediaPath: String
    public var mediaContentType: String
    public var mediaSHA256: String
    public var thumbnailFileName: String?
    public var hasLocation: Bool
    public var hasOrientation: Bool
    public var hasSensors: Bool
    public var startLatitude: Double?
    public var startLongitude: Double?
    public var endLatitude: Double?
    public var endLongitude: Double?
    public var simulationScenario: SimulationScenario?
    public var simulationSeed: UInt64?
    public var notes: String?
    public var exportedToPhotosAt: Date?
    public var lastExportedAt: Date?

    public init(
        id: UUID,
        title: String,
        createdAt: Date,
        kind: CaptureKind,
        source: CaptureSource,
        durationSeconds: Double,
        sampleCounts: CaptureSampleCounts,
        zipFileName: String,
        zipByteSize: Int64,
        mediaPath: String,
        mediaContentType: String,
        mediaSHA256: String,
        thumbnailFileName: String?,
        hasLocation: Bool,
        hasOrientation: Bool,
        hasSensors: Bool,
        startLatitude: Double?,
        startLongitude: Double?,
        endLatitude: Double?,
        endLongitude: Double?,
        simulationScenario: SimulationScenario?,
        simulationSeed: UInt64?,
        notes: String?,
        exportedToPhotosAt: Date? = nil,
        lastExportedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.kind = kind
        self.source = source
        self.durationSeconds = durationSeconds
        self.sampleCounts = sampleCounts
        self.zipFileName = zipFileName
        self.zipByteSize = zipByteSize
        self.mediaPath = mediaPath
        self.mediaContentType = mediaContentType
        self.mediaSHA256 = mediaSHA256
        self.thumbnailFileName = thumbnailFileName
        self.hasLocation = hasLocation
        self.hasOrientation = hasOrientation
        self.hasSensors = hasSensors
        self.startLatitude = startLatitude
        self.startLongitude = startLongitude
        self.endLatitude = endLatitude
        self.endLongitude = endLongitude
        self.simulationScenario = simulationScenario
        self.simulationSeed = simulationSeed
        self.notes = notes
        self.exportedToPhotosAt = exportedToPhotosAt
        self.lastExportedAt = lastExportedAt
    }
}

public struct CaptureSampleCounts: Codable, Equatable, Sendable {
    public var locations: Int
    public var headings: Int
    public var orientations: Int
    public var sensors: Int
    /// Optional for backward compatibility with pre-velocity indexes.
    public var estimatedVelocities: Int?

    public init(locations: Int = 0, headings: Int = 0, orientations: Int = 0, sensors: Int = 0, estimatedVelocities: Int? = nil) {
        self.locations = locations
        self.headings = headings
        self.orientations = orientations
        self.sensors = sensors
        self.estimatedVelocities = estimatedVelocities
    }
}

/// Everything needed to build a capture archive.
public struct CaptureDraft: Codable, Sendable {
    public var id: UUID
    public var title: String?
    public var createdAt: Date
    public var kind: CaptureKind
    public var source: CaptureSource
    public var options: CaptureOptions
    public var window: CaptureWindow
    public var mediaFileName: String
    public var mediaContentType: String
    /// In-memory media for photos and small/test captures. Ignored when `mediaFileURL` is set.
    public var mediaData: Data
    /// Recorded video already on disk. When set, the builder streams it into the ZIP instead of buffering it.
    public var mediaFileURL: URL?
    /// Disk-backed sample logs for a long video. When set, the builder streams sidecars from these logs
    /// and ignores `samples`.
    public var telemetryLog: CaptureTelemetryLog?
    public var mediaDurationSeconds: Double?
    public var mediaPixelWidth: Int?
    public var mediaPixelHeight: Int?
    public var thumbnailJPEG: Data?
    public var camera: CameraInfo?
    public var device: DeviceInfo
    public var simulation: SimulationInfo?
    public var notes: String?
    public var samples: CaptureSampleClip
    /// Optional disk-backed LiDAR depth frames recorded with this video.
    public var depthRecording: DepthRecordingInput?

    public init(
        id: UUID = UUID(),
        title: String? = nil,
        createdAt: Date = Date(),
        kind: CaptureKind,
        source: CaptureSource,
        options: CaptureOptions,
        window: CaptureWindow,
        mediaFileName: String,
        mediaContentType: String,
        mediaData: Data,
        mediaFileURL: URL? = nil,
        telemetryLog: CaptureTelemetryLog? = nil,
        mediaDurationSeconds: Double? = nil,
        mediaPixelWidth: Int? = nil,
        mediaPixelHeight: Int? = nil,
        thumbnailJPEG: Data? = nil,
        camera: CameraInfo? = nil,
        device: DeviceInfo,
        simulation: SimulationInfo? = nil,
        notes: String? = nil,
        samples: CaptureSampleClip = CaptureSampleClip(),
        depthRecording: DepthRecordingInput? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.kind = kind
        self.source = source
        self.options = options
        self.window = window
        self.mediaFileName = mediaFileName
        self.mediaContentType = mediaContentType
        self.mediaData = mediaData
        self.mediaFileURL = mediaFileURL
        self.telemetryLog = telemetryLog
        self.mediaDurationSeconds = mediaDurationSeconds
        self.mediaPixelWidth = mediaPixelWidth
        self.mediaPixelHeight = mediaPixelHeight
        self.thumbnailJPEG = thumbnailJPEG
        self.camera = camera
        self.device = device
        self.simulation = simulation
        self.notes = notes
        self.samples = samples
        self.depthRecording = depthRecording
    }
}

public struct CaptureBuildResult: Sendable {
    public let manifest: CaptureManifest
    public let record: CaptureRecord
    public let archive: ZipArchiveSummary

    public init(manifest: CaptureManifest, record: CaptureRecord, archive: ZipArchiveSummary) {
        self.manifest = manifest
        self.record = record
        self.archive = archive
    }
}

// MARK: - Naming

/// Outcome of drawing a rendered frame into a destination pixel buffer.
/// The video exporter must only append the buffer when this is `.copied`.
public enum FramePixelCopyResult: Equatable, Sendable {
    case copied
    case missingBaseAddress
    case contextUnavailable

    public var allowsAppend: Bool { self == .copied }
}

public enum CaptureNaming {
    private static let lock = NSLock()
    private static let titleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// Local-time, human-readable default title, e.g. "Photo 2026-12-20 16:55:03".
    public static func defaultTitle(kind: CaptureKind, date: Date, timeZone: TimeZone = .current) -> String {
        lock.lock()
        defer { lock.unlock() }
        titleFormatter.timeZone = timeZone
        let prefix = kind == .photo ? "Photo" : "Video"
        return "\(prefix) \(titleFormatter.string(from: date))"
    }

    public static func timestampFileComponent(date: Date, timeZone: TimeZone = .current) -> String {
        lock.lock()
        defer { lock.unlock() }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}
