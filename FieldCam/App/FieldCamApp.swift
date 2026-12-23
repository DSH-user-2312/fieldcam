import SwiftUI
import UIKit

final class FieldCamAppDelegate: NSObject, UIApplicationDelegate {
    static var supportedOrientations: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.supportedOrientations
    }
}

@main
struct FieldCamApp: App {
    @UIApplicationDelegateAdaptor(FieldCamAppDelegate.self) private var appDelegate
    @StateObject private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                .environmentObject(environment.settingsStore)
                .environmentObject(environment.library)
                .environmentObject(environment.orientationController)
                .tint(Theme.accent)
        }
    }
}
