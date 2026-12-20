import Foundation
import AVFoundation
import CoreLocation
import Photos
import Combine
import UIKit

/// Virtual-device permissions are granted deterministically so tests do not depend on simulator
/// permission prompts or persisted permission state. The API mirrors the production center.
@MainActor
final class PermissionsCenter: ObservableObject {
    @Published private(set) var cameraStatus: AVAuthorizationStatus = .authorized
    @Published private(set) var microphoneStatus: AVAuthorizationStatus = .authorized
    @Published private(set) var locationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    @Published private(set) var photosStatus: PHAuthorizationStatus = .authorized

    var hasUndeterminedPermission: Bool { false }

    func refresh() {
        cameraStatus = .authorized
        microphoneStatus = .authorized
        locationStatus = .authorizedWhenInUse
        photosStatus = .authorized
    }

    func requestNeededPermissions() {
        refresh()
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
