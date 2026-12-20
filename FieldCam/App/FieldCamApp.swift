import SwiftUI

@main
struct FieldCamApp: App {
    @StateObject private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                .environmentObject(environment.settingsStore)
                .environmentObject(environment.library)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
