import Foundation
import CoreMotion

/// Optional GPS-independent walking/running speed from Apple's system pedometer (Core Motion).
///
/// `CMPedometer` fuses the motion sensors at the system level into cumulative steps, distance
/// and pace. FieldCam converts the change in pedometer distance over time (or current pace as
/// a first-sample fallback) into a coarse m/s estimate. It does not provide per-axis velocity or
/// direction, does not use GPS, and never alters `LocationSample.speed`.
final class EstimatedVelocityTracker {
    var onSample: ((EstimatedVelocitySample) -> Void)?
    var onStatus: ((EstimatedVelocityStatus) -> Void)?

    private let pedometer = CMPedometer()
    private let staleAfter: TimeInterval = 3.0
    private var isRunning = false
    private var generation = 0
    private var lastDistanceMeters: Double?
    private var lastSteps: Int?
    private var lastEndDate: Date?
    private var lastSampleReceivedAt: Date?
    private var staleCheck: DispatchWorkItem?

    var isAvailable: Bool {
        CMPedometer.isStepCountingAvailable() && CMPedometer.isDistanceAvailable()
    }

    func start() {
        guard !isRunning else { return }
        guard isAvailable else {
            onStatus?(.unavailable)
            return
        }
        isRunning = true
        generation &+= 1
        let sessionGeneration = generation
        lastDistanceMeters = nil
        lastSteps = nil
        lastEndDate = nil
        lastSampleReceivedAt = nil
        onStatus?(.waiting)
        pedometer.startUpdates(from: Date()) { [weak self] data, error in
            DispatchQueue.main.async {
                guard let self, self.isRunning, self.generation == sessionGeneration else { return }
                if error != nil {
                    self.isRunning = false
                    self.staleCheck?.cancel()
                    self.staleCheck = nil
                    self.pedometer.stopUpdates()
                    self.onStatus?(.unavailable)
                    return
                }
                guard let data else { return }
                self.handle(data)
            }
        }
        scheduleStaleCheck()
    }

    func stop() {
        generation &+= 1
        isRunning = false
        staleCheck?.cancel()
        staleCheck = nil
        pedometer.stopUpdates()
        lastDistanceMeters = nil
        lastSteps = nil
        lastEndDate = nil
        lastSampleReceivedAt = nil
        onStatus?(.off)
    }

    private func handle(_ data: CMPedometerData) {
        let distance = data.distance?.doubleValue
        let steps = data.numberOfSteps.intValue
        let end = data.endDate
        var speed: Double?
        var cadence: Double?

        if let previousDistance = lastDistanceMeters, let previousEnd = lastEndDate {
            let interval = end.timeIntervalSince(previousEnd)
            if interval > 0.05 {
                let distanceDelta = max(0, (distance ?? previousDistance) - previousDistance)
                speed = distanceDelta / interval
                if let previousSteps = lastSteps {
                    cadence = Double(max(0, steps - previousSteps)) / interval
                }
            }
        }

        if speed == nil {
            // First callback, or a missing interval: fall back to Core Motion's current pace.
            if let pace = data.currentPace?.doubleValue, pace.isFinite, pace > 0 {
                speed = 1.0 / pace
            } else if let distance {
                let interval = end.timeIntervalSince(data.startDate)
                if interval > 0 { speed = distance / interval }
            }
        }

        if let distance { lastDistanceMeters = distance }
        lastSteps = steps
        lastEndDate = end

        guard let speed, speed.isFinite, speed >= 0 else { return }
        let sample = EstimatedVelocitySample(
            timestamp: end,
            speedMetersPerSecond: speed,
            source: .coreMotionPedometer,
            quality: .coarse,
            steps: steps,
            distanceMeters: distance,
            stepFrequencyHz: cadence
        )
        lastSampleReceivedAt = Date()
        onSample?(sample)
        onStatus?(.tracking)
        scheduleStaleCheck()
    }

    /// Core Motion may not call back at all while stationary. Do not leave an old speed
    /// displayed indefinitely: after 3 s without a new sample, mark the estimate stale.
    private func scheduleStaleCheck() {
        staleCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.lastSampleReceivedAt != nil else { return }
            self.lastSampleReceivedAt = nil
            self.onStatus?(.stale)
        }
        staleCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + staleAfter, execute: work)
    }
}
