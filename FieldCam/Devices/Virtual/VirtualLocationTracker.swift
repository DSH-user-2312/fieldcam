import Foundation
import Combine
import CoreLocation

/// Virtual GPS/compass device. It exposes the same public surface as the real CoreLocation
/// tracker and generates samples from the deterministic sensor simulator.
final class LocationTracker: ObservableObject {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    @Published private(set) var latestLocation: LocationSample?
    @Published private(set) var latestHeading: HeadingSample?
    @Published private(set) var lastError: String?

    var onLocation: ((LocationSample) -> Void)?
    var onHeading: ((HeadingSample) -> Void)?

    private let device = VirtualDeviceConfiguration.shared
    private lazy var simulator = SensorSimulator(config: device.simulation)
    private var timer: Timer?
    private var wantsLocation = false
    private var wantsHeading = false

    var isAuthorized: Bool { true }

    func requestAuthorization() {}

    func update(location: Bool, heading: Bool) {
        wantsLocation = location
        wantsHeading = heading
        guard location || heading else {
            stopTimer()
            return
        }
        if timer == nil {
            let rate = max(1, min(device.simulation.sampleRateHz, 100))
            let timer = Timer(timeInterval: 1.0 / rate, repeats: true) { [weak self] _ in
                self?.tick()
            }
            timer.tolerance = 0.004
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            tick()
        }
    }

    func stop() {
        wantsLocation = false
        wantsHeading = false
        stopTimer()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let reading = simulator.reading(atElapsed: device.elapsedSinceBoot, startDate: device.bootDate)
        if wantsLocation {
            latestLocation = reading.location
            onLocation?(reading.location)
        }
        if wantsHeading {
            latestHeading = reading.heading
            onHeading?(reading.heading)
        }
    }
}
