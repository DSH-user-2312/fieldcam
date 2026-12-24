import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var orientationController: DeviceOrientationController
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        rootContent
            .background(Theme.background.ignoresSafeArea())
            .preferredColorScheme(settingsStore.settings.appearance.preferredColorScheme)
            .onAppear { syncOrientationPolicy() }
            .onChange(of: app.selectedTab) { _, _ in syncOrientationPolicy() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { orientationController.stop() }
                else if phase == .active { syncOrientationPolicy() }
            }
    }

    /// Only the Camera screen follows gravity. Library, capture detail and Settings are
    /// always portrait, even when system rotation lock is off.
    private func syncOrientationPolicy() {
        orientationController.setCameraTabActive(app.selectedTab == .camera)
    }

    private var rootContent: some View {
        ZStack(alignment: .top) {
            TabView(selection: $app.selectedTab) {
                CameraScreen()
                    .tag(RootTab.camera)
                    .tabItem { Label("Camera", systemImage: "camera.fill") }
                    .toolbar(.hidden, for: .tabBar)

                LibraryScreen()
                    .tag(RootTab.library)
                    .tabItem { Label("Library", systemImage: "photo.on.rectangle.angled") }
                    .toolbar(.visible, for: .tabBar)

                SettingsScreen()
                    .tag(RootTab.settings)
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                    .toolbar(.visible, for: .tabBar)
            }
            .tint(Theme.accent)

            if let toast = app.toast {
                ToastView(message: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .background(Theme.background)
    }


}

private extension AppAppearance {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}