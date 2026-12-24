import Foundation

/// Classifies device posture from a gravity vector (g, device axes: x right, y up, z out of screen).
public enum PostureClassifier {
    public static func posture(gravityX: Double, gravityY: Double, gravityZ: Double) -> DevicePosture {
        let threshold = 0.65
        let ax = abs(gravityX), ay = abs(gravityY), az = abs(gravityZ)
        if az >= ax && az >= ay && az > threshold {
            return gravityZ < 0 ? .faceUp : .faceDown
        }
        if ay >= ax && ay > threshold {
            return gravityY < 0 ? .portrait : .portraitUpsideDown
        }
        if ax > threshold {
            return gravityX > 0 ? .landscapeLeft : .landscapeRight
        }
        return .unknown
    }

    public static func posture(from sample: SensorSample) -> DevicePosture {
        posture(gravityX: sample.gravityXG, gravityY: sample.gravityYG, gravityZ: sample.gravityZG)
    }
}

/// Rolling, time-indexed buffer of live sensor samples. Thread-unsafe by design: call from one queue
/// (the app uses the main actor; tests are single-threaded).
public final class CaptureSampleStore {
    /// How much history to retain for pre-roll and photo windows.
    public var retentionSeconds: TimeInterval
    public private(set) var locations: [LocationSample] = []
    public private(set) var headings: [HeadingSample] = []
    public private(set) var orientations: [OrientationSample] = []
    public private(set) var sensors: [SensorSample] = []
    public private(set) var estimatedVelocity: [EstimatedVelocitySample] = []

    public init(retentionSeconds: TimeInterval = 120) {
        self.retentionSeconds = max(1, retentionSeconds)
    }

    public var latestLocation: LocationSample? { locations.last }
    public var latestHeading: HeadingSample? { headings.last }
    public var latestOrientation: OrientationSample? { orientations.last }
    public var latestSensor: SensorSample? { sensors.last }
    public var latestEstimatedVelocity: EstimatedVelocitySample? { estimatedVelocity.last }

    public var latestTimestamp: Date? {
        var latest: Date?
        for date in [locations.last?.timestamp, headings.last?.timestamp, orientations.last?.timestamp, sensors.last?.timestamp, estimatedVelocity.last?.timestamp].compactMap({ $0 }) {
            if let current = latest {
                if date > current { latest = date }
            } else {
                latest = date
            }
        }
        return latest
    }

    public func ingest(location sample: LocationSample) {
        locations.append(sample)
        prune()
    }

    public func ingest(heading sample: HeadingSample) {
        headings.append(sample)
        prune()
    }

    public func ingest(orientation sample: OrientationSample) {
        orientations.append(sample)
        prune()
    }

    public func ingest(sensor sample: SensorSample) {
        sensors.append(sample)
        prune()
    }

    public func ingest(estimatedVelocity sample: EstimatedVelocitySample) {
        estimatedVelocity.append(sample)
        prune()
    }

    public func ingest(_ snapshot: SensorSnapshot) {
        if let sample = snapshot.location { locations.append(sample) }
        if let sample = snapshot.heading { headings.append(sample) }
        if let sample = snapshot.orientation { orientations.append(sample) }
        if let sample = snapshot.motion { sensors.append(sample) }
        prune()
    }

    /// Remove samples older than `latestTimestamp - retentionSeconds`.
    public func prune(now: Date? = nil) {
        guard let reference = now ?? latestTimestamp else { return }
        let cutoff = reference.addingTimeInterval(-retentionSeconds)
        if let first = locations.first, first.timestamp < cutoff {
            locations.removeAll { $0.timestamp < cutoff }
        }
        if let first = headings.first, first.timestamp < cutoff {
            headings.removeAll { $0.timestamp < cutoff }
        }
        if let first = orientations.first, first.timestamp < cutoff {
            orientations.removeAll { $0.timestamp < cutoff }
        }
        if let first = sensors.first, first.timestamp < cutoff {
            sensors.removeAll { $0.timestamp < cutoff }
        }
        if let first = estimatedVelocity.first, first.timestamp < cutoff {
            estimatedVelocity.removeAll { $0.timestamp < cutoff }
        }
    }

    /// Slice all buffers to samples whose timestamps fall inside `[from, to]` (inclusive).
    public func clip(from: Date, to: Date) -> CaptureSampleClip {
        let lower = min(from, to)
        let upper = max(from, to)
        return CaptureSampleClip(
            locations: locations.filter { $0.timestamp >= lower && $0.timestamp <= upper },
            headings: headings.filter { $0.timestamp >= lower && $0.timestamp <= upper },
            orientations: orientations.filter { $0.timestamp >= lower && $0.timestamp <= upper },
            sensors: sensors.filter { $0.timestamp >= lower && $0.timestamp <= upper },
            estimatedVelocitySamples: estimatedVelocity.filter { $0.timestamp >= lower && $0.timestamp <= upper }
        )
    }

    public func clear() {
        locations.removeAll(keepingCapacity: true)
        headings.removeAll(keepingCapacity: true)
        orientations.removeAll(keepingCapacity: true)
        sensors.removeAll(keepingCapacity: true)
        estimatedVelocity.removeAll(keepingCapacity: true)
    }
}
