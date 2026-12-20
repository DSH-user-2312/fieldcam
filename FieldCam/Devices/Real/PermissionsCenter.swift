import Foundation
import AVFoundation
import CoreLocation
import Photos
import Combine
import UIKit

private final class LocationPermissionDelegate: NSObject, CLLocationManagerDelegate {
    var onChange: (() -> Void)?

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            self?.onChange?()
        }
    }
}

/// Tracks and requests the iOS permissions FieldCam uses. Statuses are refreshed on demand and when the app returns to the foreground.
@MainActor
final class PermissionsCenter: ObservableObject {
    @Published private(set) var cameraStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var microphoneStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published private(set) var locationStatus: CLAuthorizationStatus
    @Published private(set) var photosStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)

    private let locationManager = CLLocationManager()
    private let locationDelegate = LocationPermissionDelegate()

    init() {
        locationStatus = locationManager.authorizationStatus
        locationManager.delegate = locationDelegate
        locationDelegate.onChange = { [weak self] in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }

    var hasUndeterminedPermission: Bool {
        cameraStatus == .notDetermined
            || microphoneStatus == .notDetermined
            || locationStatus == .notDetermined
            || photosStatus == .notDetermined
    }

    func refresh() {
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        locationStatus = locationManager.authorizationStatus
        photosStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    }

    func requestNeededPermissions() {
        refresh()
        if cameraStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        }
        if microphoneStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        }
        if locationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
        if photosStatus == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        }
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: Status text

    static func text(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Allowed"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not requested"
        @unknown default: return "Unknown"
        }
    }

    static func text(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While Using App"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not requested"
        @unknown default: return "Unknown"
        }
    }

    static func text(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Allowed"
        case .limited: return "Limited"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not requested"
        @unknown default: return "Unknown"
        }
    }
}
