import Foundation

/// Configuration for the deterministic synthetic sensor feed used by Simulator Mode and tests.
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

public struct SimulatedReading: Equatable, Sendable {
    public var index: Int
    public var elapsed: TimeInterval
    public var timestamp: Date
    public var location: LocationSample
    public var heading: HeadingSample
    public var orientation: OrientationSample
    public var sensor: SensorSample

    public var snapshot: SensorSnapshot {
        SensorSnapshot(
            location: location,
            heading: heading,
            orientation: orientation,
            motion: sensor,
            pressureHectopascals: sensor.pressureHectopascals,
            relativeAltitudeMeters: sensor.relativeAltitudeMeters
        )
    }
}

/// Stateless, deterministic sensor simulator. Every sample is a pure function of (config, sample index),
/// so any window can be regenerated identically and the app and offline tests observe the same numbers.
public struct SensorSimulator: Sendable {
    public static let generatorVersion = "1.0"

    public let config: SimulationConfig
    private let rate: Double

    public init(config: SimulationConfig = SimulationConfig()) {
        var normalized = config
        if !(normalized.sampleRateHz.isFinite) || normalized.sampleRateHz <= 0 {
            normalized.sampleRateHz = 20
        }
        normalized.sampleRateHz = min(max(normalized.sampleRateHz, 1), 100)
        if !(normalized.noiseScale.isFinite) || normalized.noiseScale < 0 {
            normalized.noiseScale = 0
        }
        self.config = normalized
        self.rate = normalized.sampleRateHz
    }

    public var simulationInfo: SimulationInfo {
        SimulationInfo(config: config)
    }

    // MARK: Public sampling API

    public func reading(atElapsed elapsed: TimeInterval, startDate: Date) -> SimulatedReading {
        let index = max(0, Int((elapsed * rate).rounded()))
        return reading(index: index, startDate: startDate)
    }

    public func readings(from: TimeInterval, to: TimeInterval, startDate: Date) -> [SimulatedReading] {
        let lower = max(0, Int(ceil(from * rate - 1e-9)))
        let upper = Int(floor(to * rate + 1e-9))
        guard upper >= lower else { return [] }
        return (lower...upper).map { reading(index: $0, startDate: startDate) }
    }

    public func readings(duration: TimeInterval, startDate: Date) -> [SimulatedReading] {
        readings(from: 0, to: max(0, duration), startDate: startDate)
    }

    public func sampleClip(from: TimeInterval, to: TimeInterval, startDate: Date) -> CaptureSampleClip {
        let frames = readings(from: from, to: to, startDate: startDate)
        return CaptureSampleClip(
            locations: frames.map { $0.location },
            headings: frames.map { $0.heading },
            orientations: frames.map { $0.orientation },
            sensors: frames.map { $0.sensor }
        )
    }

    /// Clip covering `[recordStart - preRoll, recordEnd + postRoll]` in elapsed seconds.
    public func sampleClip(recordStart: TimeInterval, recordEnd: TimeInterval, options: CaptureOptions, startDate: Date) -> CaptureSampleClip {
        sampleClip(
            from: max(0, recordStart - max(0, options.preRollSeconds)),
            to: max(recordStart, recordEnd) + max(0, options.postRollSeconds),
            startDate: startDate
        )
    }

    /// Latest live snapshot at an elapsed time (used by the in-app HUD).
    public func snapshot(atElapsed elapsed: TimeInterval, startDate: Date) -> SensorSnapshot {
        reading(atElapsed: elapsed, startDate: startDate).snapshot
    }

    // MARK: Frame generation

    public func reading(index: Int, startDate: Date) -> SimulatedReading {
        let idx = max(0, index)
        let t = Double(idx) / rate
        let timestamp = startDate.addingTimeInterval(t)
        let scenario = config.scenario

        // --- Path, speed, course ---
        let position = pathPosition(t)
        let dt = 1.0 / max(rate, 10.0)
        let ahead = pathPosition(t + dt)
        let behind = pathPosition(t - dt)
        let velEast = (ahead.east - behind.east) / (2 * dt)
        let velNorth = (ahead.north - behind.north) / (2 * dt)
        let speed = hypot(velEast, velNorth)
        let course = CaptureSummaryBuilder.normalizeHeading(atan2(velEast, velNorth) * 180 / .pi)
        let courseRate = courseRateDegreesPerSecond(t, dt: dt)

        // Low-frequency GPS wander (deterministic, in meters).
        let wanderScale: Double = scenario == .still ? 1.0 : 0.35
        let wanderEast = wanderScale * (0.8 * sin(0.17 * t + 0.5) + 0.3 * sin(0.43 * t + 1.0)) + noise(11, idx) * 0.08
        let wanderNorth = wanderScale * (0.7 * sin(0.13 * t + 1.7) + 0.25 * sin(0.39 * t)) + noise(12, idx) * 0.08

        let latRad = config.baseLatitude * .pi / 180
        let metersPerDegLat = 111_320.0
        let metersPerDegLon = 111_320.0 * max(0.1, cos(latRad))
        let latitude = config.baseLatitude + (position.north + wanderNorth) / metersPerDegLat
        let longitude = config.baseLongitude + (position.east + wanderEast) / metersPerDegLon

        let altitudeOffset = altitudeOffsetMeters(t)
        let altitude = config.baseAltitudeMeters + altitudeOffset + noise(13, idx) * 0.04

        let locationAccuracyBase: Double
        switch scenario {
        case .walk: locationAccuracyBase = 4.0
        case .drive: locationAccuracyBase = 3.0
        case .still: locationAccuracyBase = 5.0
        }
        let horizontalAccuracy = locationAccuracyBase + abs(noise(14, idx)) * 0.5
        let verticalAccuracy = horizontalAccuracy * 1.4
        let location = LocationSample(
            timestamp: timestamp,
            latitude: latitude,
            longitude: longitude,
            altitude: altitude,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: verticalAccuracy,
            speed: speed,
            course: course,
            floor: nil
        )

        // --- Heading / bearing ---
        let oscillation = headingOscillation(t)
        let headingRate = courseRate + headingOscillationDerivative(t)
        let trueHeading = CaptureSummaryBuilder.normalizeHeading(course + oscillation)
        let declination = -0.4 // approximate magnetic declination for the default region (degrees east)
        let magneticHeading = CaptureSummaryBuilder.normalizeHeading(trueHeading - declination)
        let headingAccuracyBase: Double
        switch scenario {
        case .walk: headingAccuracyBase = 3.0
        case .drive: headingAccuracyBase = 2.0
        case .still: headingAccuracyBase = 4.0
        }
        let headingAccuracy = headingAccuracyBase + abs(noise(21, idx)) * 0.8
        let heading = HeadingSample(
            timestamp: timestamp,
            trueHeading: CaptureSummaryBuilder.normalizeHeading(trueHeading + noise(22, idx) * 0.25),
            magneticHeading: CaptureSummaryBuilder.normalizeHeading(magneticHeading + noise(23, idx) * 0.25),
            accuracy: headingAccuracy
        )

        // --- Attitude ---
        let roll = CaptureSummaryBuilder.normalizeSigned(rollDegrees(t) + noise(31, idx) * 0.15)
        let pitch = pitchDegrees(t) + noise(32, idx) * 0.15
        let yaw = CaptureSummaryBuilder.normalizeHeading(magneticHeading + noise(33, idx) * 0.2)

        let rollRate = (rollDegrees(t + dt) - rollDegrees(t - dt)) / (2 * dt)
        let pitchRate = (pitchDegrees(t + dt) - pitchDegrees(t - dt)) / (2 * dt)
        let radians = Double.pi / 180.0
        let gyroX = rollRate * radians + noise(41, idx) * 0.008
        let gyroY = pitchRate * radians + noise(42, idx) * 0.008
        let gyroZ = headingRate * radians + noise(43, idx) * 0.008

        // --- Gravity and user acceleration ---
        let rollRad = roll * radians
        let pitchRad = pitch * radians
        let gravityX = -sin(rollRad) * cos(pitchRad)
        let gravityY = -sin(pitchRad)
        let gravityZ = -cos(rollRad) * cos(pitchRad)

        let accel: (x: Double, y: Double, z: Double)
        switch scenario {
        case .walk:
            let f = 1.85
            let a = 2 * Double.pi * f
            accel = (
                0.075 * sin(a * 0.5 * t + 1.0) + noise(51, idx) * 0.022,
                0.23 * sin(a * t) + noise(52, idx) * 0.028,
                0.065 * sin(a * 0.5 * t + 0.4) + noise(53, idx) * 0.022
            )
        case .drive:
            accel = (
                0.55 + 0.14 * sin(2 * Double.pi * 0.3 * t) + noise(51, idx) * 0.03,
                0.045 * sin(2 * Double.pi * 1.2 * t) + noise(52, idx) * 0.015,
                0.10 * sin(2 * Double.pi * 0.22 * t + 0.5) + noise(53, idx) * 0.02
            )
        case .still:
            let breath = 2 * Double.pi * 0.22 * t
            accel = (
                0.012 * sin(breath) + noise(51, idx) * 0.004,
                0.006 * sin(breath * 0.6 + 0.7) + noise(52, idx) * 0.003,
                0.010 * sin(breath + 0.3) + noise(53, idx) * 0.004
            )
        }

        // --- Magnetometer ---
        let magneticX = 19.0 * sin(yaw * radians) + 2.0 * cos(pitchRad) + noise(61, idx) * 0.35
        let magneticY = -8.5 + 2.5 * sin(rollRad) + noise(62, idx) * 0.35
        let magneticZ = -41.5 + 1.5 * cos(yaw * radians) + noise(63, idx) * 0.35

        // --- Barometer ---
        let pressure = 1012.5 - 0.12 * altitudeOffset + 0.25 * sin(2 * Double.pi * 0.02 * t) + noise(71, idx) * 0.03

        let sensor = SensorSample(
            timestamp: timestamp,
            userAccelerationXG: accel.x,
            userAccelerationYG: accel.y,
            userAccelerationZG: accel.z,
            gravityXG: gravityX,
            gravityYG: gravityY,
            gravityZG: gravityZ,
            rotationRateXRadS: gyroX,
            rotationRateYRadS: gyroY,
            rotationRateZRadS: gyroZ,
            magneticFieldXMicrotesla: magneticX,
            magneticFieldYMicrotesla: magneticY,
            magneticFieldZMicrotesla: magneticZ,
            magneticFieldAccuracy: 2,
            attitudeRollDegrees: roll,
            attitudePitchDegrees: pitch,
            attitudeYawDegrees: yaw,
            pressureHectopascals: pressure,
            relativeAltitudeMeters: altitudeOffset
        )

        let orientation = OrientationSample(
            timestamp: timestamp,
            rollDegrees: roll,
            pitchDegrees: pitch,
            yawDegrees: yaw,
            trueHeadingDegrees: trueHeading,
            magneticHeadingDegrees: magneticHeading,
            headingAccuracyDegrees: headingAccuracy,
            posture: .portrait
        )

        return SimulatedReading(
            index: idx,
            elapsed: t,
            timestamp: timestamp,
            location: location,
            heading: heading,
            orientation: orientation,
            sensor: sensor
        )
    }

    // MARK: Deterministic noise

    private func splitMix64(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform noise in [-noiseScale, noiseScale], keyed by seed, channel and sample index.
    private func noise(_ channel: UInt64, _ index: Int) -> Double {
        var x = config.seed &+ 0xD1B54A32D192ED03 &* (channel &+ 1)
        x ^= UInt64(index &+ 1) &* 0x9E3779B97F4A7C15
        let mixed = splitMix64(x)
        let unit = Double(mixed >> 11) * (1.0 / 9_007_199_254_740_992.0) // 2^53
        return (unit * 2.0 - 1.0) * config.noiseScale
    }

    // MARK: Scenario kinematics

    /// East/North offset in meters from the configured base coordinate.
    private func pathPosition(_ t: Double) -> (east: Double, north: Double) {
        switch config.scenario {
        case .walk:
            let w = 2 * Double.pi / 40.0
            return (
                15.0 * cos(w * t) + 2.0 * sin(3 * w * t),
                15.0 * sin(w * t) + 1.5 * cos(2 * w * t)
            )
        case .drive:
            let w = 2 * Double.pi / 20.0
            return (
                82.0 * cos(w * t) + 5.0 * sin(2 * w * t + 0.4),
                82.0 * sin(w * t) + 3.0 * cos(2 * w * t)
            )
        case .still:
            return (
                1.2 * sin(0.11 * t) + 0.4 * sin(0.37 * t),
                0.9 * sin(0.09 * t + 1.0)
            )
        }
    }

    private func altitudeOffsetMeters(_ t: Double) -> Double {
        switch config.scenario {
        case .walk: return 0.6 * sin(0.15 * t)
        case .drive: return 2.2 * sin(0.11 * t + 0.6)
        case .still: return 0.15 * sin(0.21 * t)
        }
    }

    private func headingOscillation(_ t: Double) -> Double {
        switch config.scenario {
        case .walk: return 9.0 * sin(0.45 * t) + 3.0 * sin(1.1 * t + 0.3)
        case .drive: return 2.5 * sin(0.25 * t)
        case .still: return 12.0 * sin(0.07 * t) + 4.0 * sin(0.31 * t)
        }
    }

    private func headingOscillationDerivative(_ t: Double) -> Double {
        switch config.scenario {
        case .walk: return 4.05 * cos(0.45 * t) + 3.3 * cos(1.1 * t + 0.3)
        case .drive: return 0.625 * cos(0.25 * t)
        case .still: return 0.84 * cos(0.07 * t) + 1.24 * cos(0.31 * t)
        }
    }

    /// Rate of change of the true heading in degrees per second (unwrapped).
    private func courseRateDegreesPerSecond(_ t: Double, dt: Double) -> Double {
        let p0 = pathPosition(t)
        let ahead = pathPosition(t + dt)
        let behind = pathPosition(t - dt)
        let velAhead = (
            east: (ahead.east - p0.east) / dt,
            north: (ahead.north - p0.north) / dt
        )
        let velBehind = (
            east: (p0.east - behind.east) / dt,
            north: (p0.north - behind.north) / dt
        )
        let courseAhead = atan2(velAhead.east, velAhead.north) * 180 / .pi
        let courseHere = atan2((ahead.east - behind.east), (ahead.north - behind.north)) * 180 / .pi
        let courseBehind = atan2(velBehind.east, velBehind.north) * 180 / .pi
        let forward = CaptureSummaryBuilder.shortestDelta(from: courseHere, to: courseAhead)
        let backward = CaptureSummaryBuilder.shortestDelta(from: courseBehind, to: courseHere)
        guard abs(forward) < 90, abs(backward) < 90 else { return 0 }
        return (forward + backward) / (2 * dt)
    }

    private func rollDegrees(_ t: Double) -> Double {
        switch config.scenario {
        case .walk: return 2.0 + 3.2 * sin(2 * Double.pi * 0.925 * t + 0.3)
        case .drive: return 1.5 + 1.4 * sin(2 * Double.pi * 0.8 * t)
        case .still: return 1.0 + 0.6 * sin(2 * Double.pi * 0.22 * t)
        }
    }

    private func pitchDegrees(_ t: Double) -> Double {
        switch config.scenario {
        case .walk: return 78.0 + 2.2 * sin(2 * Double.pi * 1.85 * t + 0.4)
        case .drive: return 82.0 + 0.7 * sin(2 * Double.pi * 1.05 * t)
        case .still: return 76.0 + 0.8 * sin(2 * Double.pi * 0.22 * t + 0.8)
        }
    }
}

private extension CaptureSummaryBuilder {
    static func normalizeSigned(_ degrees: Double) -> Double {
        let value = normalizeHeading(degrees + 180) - 180
        return value
    }
}
