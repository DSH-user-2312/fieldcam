import Foundation
import Combine
import CoreLocation

/// CoreLocation wrapper that publishes normalized GPS and heading samples.
final class LocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var latestLocation: LocationSample?
    @Published private(set) var latestHeading: HeadingSample?
    @Published private(set) var lastError: String?

    var onLocation: ((LocationSample) -> Void)?
    var onHeading: ((HeadingSample) -> Void)?

    private var wantsLocation = false
    private var wantsHeading = false
    private var isUpdatingLocation = false
    private var isUpdatingHeading = false

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.headingFilter = 1
        manager.headingOrientation = .portrait
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .otherNavigation
    }

    var isAuthorized: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    func requestAuthorization() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Enables or disables GPS fixes and compass headings independently.
    func update(location: Bool, heading: Bool) {
        wantsLocation = location
        wantsHeading = heading
        let status = manager.authorizationStatus
        authorizationStatus = status

        guard location || heading else {
            stopUpdates()
            return
        }
        switch status {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            startUpdates()
        default:
            stopUpdates()
        }
    }

    func stop() {
        wantsLocation = false
        wantsHeading = false
        stopUpdates()
    }

    private func startUpdates() {
        if wantsLocation {
            if !isUpdatingLocation {
                manager.startUpdatingLocation()
                isUpdatingLocation = true
            }
        } else if isUpdatingLocation {
            manager.stopUpdatingLocation()
            isUpdatingLocation = false
        }

        if wantsHeading && CLLocationManager.headingAvailable() {
            if !isUpdatingHeading {
                manager.startUpdatingHeading()
                isUpdatingHeading = true
            }
        } else if isUpdatingHeading {
            manager.stopUpdatingHeading()
            isUpdatingHeading = false
        }
    }

    private func stopUpdates() {
        if isUpdatingLocation {
            manager.stopUpdatingLocation()
            isUpdatingLocation = false
        }
        if isUpdatingHeading {
            manager.stopUpdatingHeading()
            isUpdatingHeading = false
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.authorizationStatus = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                if self.wantsLocation || self.wantsHeading { self.startUpdates() }
            } else {
                self.stopUpdates()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let sample = LocationSample(
            timestamp: location.timestamp,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: location.altitude,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy,
            speed: location.speed >= 0 ? location.speed : -1,
            course: location.course >= 0 ? location.course : -1,
            floor: location.floor?.level
        )
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.latestLocation = sample
            self.onLocation?(sample)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let sample = HeadingSample(
            timestamp: newHeading.timestamp,
            trueHeading: newHeading.trueHeading >= 0 ? newHeading.trueHeading : nil,
            magneticHeading: newHeading.magneticHeading,
            accuracy: newHeading.headingAccuracy
        )
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.latestHeading = sample
            self.onHeading?(sample)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let clError = error as? CLError, clError.code == .locationUnknown { return }
        DispatchQueue.main.async { [weak self] in
            self?.lastError = error.localizedDescription
        }
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        true
    }
}
