import Foundation

/// Deterministic virtual pedometer for the separate virtual-device target. It mirrors the real
/// tracker's API. Walking uses the simulator's path speed with a small coarse-estimate bias;
/// standing still reports zero speed. Driving is intentionally unavailable because a pedometer
/// does not estimate vehicle velocity.
final class EstimatedVelocityTracker {
    var onSample: ((EstimatedVelocitySample) -> Void)?
    var onStatus: ((EstimatedVelocityStatus) -> Void)?

    private let device = VirtualDeviceConfiguration.shared
    private var simulator = SensorSimulator()
    private var timer: Timer?
    private var startDate = Date()
    private var startElapsed = 0.0
    private var isRunning = false

    var isAvailable: Bool { device.simulation.scenario != .drive }

    func start() {
        guard !isRunning else { return }
        guard isAvailable else {
            onStatus?(.unavailable)
            return
        }
        isRunning = true
        simulator = SensorSimulator(config: device.simulation)
        startDate = Date()
        startElapsed = device.elapsedSinceBoot
        onStatus?(.waiting)
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        onStatus?(.off)
    }

    private func tick() {
        guard isRunning else { return }
        let elapsed = max(0, device.elapsedSinceBoot - startElapsed)
        let reading = simulator.reading(atElapsed: elapsed, startDate: startDate)
        let scenario = device.simulation.scenario
        let speed = scenario == .walk ? max(0, reading.location.speed * 0.97) : 0
        let sample = EstimatedVelocitySample(
            timestamp: reading.timestamp,
            speedMetersPerSecond: speed,
            source: .coreMotionPedometer,
            quality: .coarse,
            steps: scenario == .walk ? Int(elapsed * 1.85) : 0,
            distanceMeters: scenario == .walk ? elapsed * speed : 0,
            stepFrequencyHz: scenario == .walk ? 1.85 : 0
        )
        onSample?(sample)
        onStatus?(.tracking)
    }
}
