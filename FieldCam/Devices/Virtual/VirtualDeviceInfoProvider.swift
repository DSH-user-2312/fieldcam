import Foundation
import UIKit

/// Virtual-device identity. The model string mirrors the target physical test hardware
/// (iPhone 12 Pro Max), while appName/appId/provenance still mark the run as virtual/simulated.
enum DeviceInfoProvider {
    static func current() -> DeviceInfo {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let appName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "FieldCam Virtual"
        let appId = bundle.bundleIdentifier ?? "com.fieldcam.app.virtual"
        return DeviceInfo(
            model: "iPhone 12 Pro Max",
            systemName: UIDevice.current.systemName,
            systemVersion: UIDevice.current.systemVersion,
            appVersion: version,
            appBuild: build,
            appName: appName,
            appId: appId
        )
    }
}
