import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore

    var body: some View {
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
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(settingsStore.settings.appearance.preferredColorScheme)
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
