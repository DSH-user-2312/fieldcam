import Foundation
import Combine

/// Virtual CoreMotion/barometer device. It mirrors the real tracker's API and publishes the
/// deterministic sensor stream at the rate the app requested.
final class MotionTracker: ObservableObject {
    @Published private(set) var isAvailable: Bool = true
    @Published private(set) var hasBarometer: Bool = true
    private(set) var currentRateHz: Double = 0

    var onSample: ((SensorSample) -> Void)?

    private let device = VirtualDeviceConfiguration.shared
    private var simulator = SensorSimulator()
    private var timer: Timer?

    var isDeviceMotionAvailable: Bool { true }

    func start(rateHz: Double) {
        stop()
        let clampedRate = max(1.0, min(rateHz, 100.0))
        currentRateHz = clampedRate
        var config = device.simulation
        config.sampleRateHz = clampedRate
        simulator = SensorSimulator(config: config)
        isAvailable = true
        let timer = Timer(timeInterval: 1.0 / clampedRate, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        currentRateHz = 0
    }

    private func tick() {
        let reading = simulator.reading(atElapsed: device.elapsedSinceBoot, startDate: device.bootDate)
        onSample?(reading.sensor)
    }
}
