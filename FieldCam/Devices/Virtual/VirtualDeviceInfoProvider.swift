import Foundation
import UIKit

/// Virtual-device identity. The app's capture manifest therefore names the virtual device rather
/// than pretending to be physical iPhone hardware.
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
            model: "FieldCam Virtual Device",
            systemName: UIDevice.current.systemName,
            systemVersion: UIDevice.current.systemVersion,
            appVersion: version,
            appBuild: build,
            appName: appName,
            appId: appId
        )
    }
}
