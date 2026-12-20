import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppEnvironment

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
    }
}
