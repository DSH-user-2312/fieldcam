import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppEnvironment

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $app.selectedTab) {
                CameraScreen()
                    .tag(RootTab.camera)
                    .toolbar(.hidden, for: .tabBar)

                LibraryScreen()
                    .tag(RootTab.library)

                SettingsScreen()
                    .tag(RootTab.settings)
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
