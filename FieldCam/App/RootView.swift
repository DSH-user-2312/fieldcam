import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var orientationController: DeviceOrientationController
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            let orientation = orientationController.interfaceOrientation
            let rotates = landscape && (orientation == .landscapeLeft || orientation == .landscapeRight)
            let canvas = rotates ? CGSize(width: proxy.size.height, height: proxy.size.width) : proxy.size
            let angle: Double = rotates ? (orientation == .landscapeRight ? -90 : 90) : 0
            let insets = logicalSafeAreaInsets(in: proxy.size, raw: windowSafeAreaInsets, orientation: orientation)

            rootContent
                .padding(insets)
                .frame(width: canvas.width, height: canvas.height)
                .rotationEffect(.degrees(angle))
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(settingsStore.settings.appearance.preferredColorScheme)
        .onAppear { orientationController.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { orientationController.stop() }
            else if phase == .active { orientationController.start() }
        }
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

    private var windowSafeAreaInsets: UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else { return .zero }
        return window.safeAreaInsets
    }

    /// The rotated portrait canvas is laid out inside the original window's safe area. Edge names
    /// are mapped to the logical portrait layout, whose top follows the physical top edge.
    private func logicalSafeAreaInsets(in size: CGSize, raw: UIEdgeInsets, orientation: UIInterfaceOrientation) -> EdgeInsets {
        switch orientation {
        case .landscapeLeft:
            return EdgeInsets(top: raw.right, leading: raw.top, bottom: raw.left, trailing: raw.bottom)
        case .landscapeRight:
            return EdgeInsets(top: raw.left, leading: raw.bottom, bottom: raw.right, trailing: raw.top)
        default:
            return EdgeInsets(top: raw.top, leading: raw.left, bottom: raw.bottom, trailing: raw.right)
        }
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
