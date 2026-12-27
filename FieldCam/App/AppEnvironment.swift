import SwiftUI
import UIKit
import CoreMotion

enum RootTab: Hashable {
    case camera
    case library
    case settings
}

enum ToastStyle {
    case success
    case info
    case warning
    case error

    var tint: Color {
        switch self {
        case .success: return Theme.success
        case .info: return Theme.teal
        case .warning: return Theme.accent
        case .error: return Theme.danger
        }
    }

    var defaultIcon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let icon: String
    let style: ToastStyle
}

@MainActor
final class AppEnvironment: ObservableObject {
    @Published var selectedTab: RootTab = .camera
    @Published var toast: ToastMessage?
    @Published var pendingCrashReport: DiagnosticCrashReport?
    @Published var isCameraCaptureBusy = false
    /// Viewer analysis/export/load can outlive the detail screen after a tab switch.
    @Published var isViewerProcessing = false

    let settingsStore: SettingsStore
    let library: LibraryStore
    let orientationController = DeviceOrientationController()

    private var toastDismissTask: Task<Void, Never>?

    init() {
        self.settingsStore = SettingsStore()
        self.library = LibraryStore()
        let info = DeviceInfoProvider.current()
        DiagnosticJournal.shared.configure(directoryURL: Self.diagnosticDirectoryURL)
        let report = DiagnosticJournal.shared.beginSession(DiagnosticSessionInfo(
            appVersion: info.appVersion, appBuild: info.appBuild, model: info.model,
            systemName: info.systemName, systemVersion: info.systemVersion
        ))
        // Automated simulator screenshots/UI tests force-terminate the app, which looks like an
        // abnormal exit. Their explicit opt-in keeps the blocking report prompt out of the camera UI.
        if ProcessInfo.processInfo.environment["FIELDCAM_DISABLE_CRASH_PROMPT"] == "1" {
            if report != nil { DiagnosticJournal.shared.acknowledgeCrashReport() }
            pendingCrashReport = nil
        } else {
            pendingCrashReport = report
        }
    }

    private static var diagnosticDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("FieldCam/Diagnostics", isDirectory: true)
    }

    /// Opens the prefilled GitHub form; the user reviews and submits it. Nothing is posted by the app.
    /// The alert closure captures the report explicitly because SwiftUI may clear the alert item
    /// binding before the button action executes.
    func reportPendingCrash(_ report: DiagnosticCrashReport) {
        guard let issueLink = DiagnosticIssueLinkBuilder.make(for: report) else {
            pendingCrashReport = report
            showToast("Could not create the GitHub report link", style: .error, icon: "exclamationmark.triangle.fill")
            return
        }
        if let clipboardText = issueLink.clipboardText {
            UIPasteboard.general.string = clipboardText
        }
        UIApplication.shared.open(issueLink.url, options: [:]) { [weak self] opened in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if opened {
                    DiagnosticJournal.shared.acknowledgeCrashReport()
                    if self.pendingCrashReport?.id == report.id { self.pendingCrashReport = nil }
                    if issueLink.bodyWasTruncated {
                        self.showToast("GitHub opened — paste the copied full report into the body.", style: .info, icon: "doc.on.clipboard")
                    }
                } else {
                    // Writing the report back re-presents the alert and gives the user a visible reason.
                    UIPasteboard.general.string = report.body
                    self.pendingCrashReport = report
                    self.showToast("Could not open GitHub — the report is still pending and on your clipboard.", style: .warning, icon: "doc.on.clipboard")
                }
            }
        }
    }

    func dismissPendingCrashReport() {
        DiagnosticJournal.shared.acknowledgeCrashReport()
        pendingCrashReport = nil
    }

    func showToast(_ text: String, style: ToastStyle = .success, icon: String? = nil) {
        let message = ToastMessage(text: text, icon: icon ?? style.defaultIcon, style: style)
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            toast = message
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            if self?.toast?.id == message.id {
                withAnimation(.easeInOut(duration: 0.25)) {
                    self?.toast = nil
                }
            }
        }
    }

    func openTab(_ tab: RootTab) {
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedTab = tab
        }
    }
}


/// Physical device orientation independent of the system Portrait Orientation Lock. In Camera mode
/// it forces the whole interface to follow the phone's gravity; recording locks the current
/// orientation until recording finishes. Uses CoreMotion because UIDevice orientation can be
/// filtered by the system orientation lock.
@MainActor
final class DeviceOrientationController: ObservableObject {
    @Published private(set) var interfaceOrientation: UIInterfaceOrientation = .portrait
    @Published private(set) var isLocked = false

    private let motionManager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.fieldcam.orientation"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var latestPhysical: UIInterfaceOrientation = .portrait
    private var pending: UIInterfaceOrientation?
    private var pendingCount = 0
    private var isRunning = false
    private var isCameraTabActive = false

    /// Camera is the only gravity-driven screen. Library/Settings (and anything presented from
    /// them) are forced to portrait regardless of whether system rotation lock is enabled.
    func setCameraTabActive(_ active: Bool) {
        isCameraTabActive = active
        if active {
            start()
        } else {
            stop()
        }
    }

    private func enforcePortraitOutsideCamera() {
        interfaceOrientation = .portrait
        FieldCamAppDelegate.supportedOrientations = .portrait
        guard let scene = activeWindowScene else { return }
        scene.windows.first(where: { $0.isKeyWindow })?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
    }

    private var activeWindowScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    func start() {
#if VIRTUAL_DEVICE
        // The Simulator has no physical device-motion source. The virtual-only UI-test
        // launch value drives the same interface-orientation request as a real rotation.
        if let forced = virtualTestOrientation {
            latestPhysical = forced
            if !isLocked { setInterfaceOrientation(forced) }
            return
        }
#endif
        guard !isRunning, motionManager.isDeviceMotionAvailable else { return }
        isRunning = true
        motionManager.deviceMotionUpdateInterval = 0.2
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            Task { @MainActor [weak self] in
                self?.consume(gravityX: gravity.x, gravityY: gravity.y)
            }
        }
    }

#if VIRTUAL_DEVICE
    private var virtualTestOrientation: UIInterfaceOrientation? {
        switch ProcessInfo.processInfo.environment["FIELDCAM_VDEV_ORIENTATION"] {
        case "landscapeLeft": return .landscapeLeft
        case "landscapeRight": return .landscapeRight
        default: return nil
        }
    }
#endif

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        isRunning = false
        isCameraTabActive = false
        pending = nil
        pendingCount = 0
        // Every suspension (tab change or backgrounding) must also reconcile the supported
        // orientation mask; otherwise a rotated camera can leak landscape into another screen.
        enforcePortraitOutsideCamera()
    }

    func lock() { isLocked = true }

    func unlock() {
        guard isLocked else { return }
        isLocked = false
        guard isCameraTabActive else { return }
        setInterfaceOrientation(latestPhysical)
    }

    private func consume(gravityX: Double, gravityY: Double) {
        let next: UIInterfaceOrientation?
        if gravityX > 0.55 && abs(gravityX) > abs(gravityY) { next = .landscapeLeft }
        else if gravityX < -0.55 && abs(gravityX) > abs(gravityY) { next = .landscapeRight }
        else if gravityY < -0.55 { next = .portrait }
        else { next = nil }
        guard let next else { pending = nil; pendingCount = 0; return }
        if pending == next { pendingCount += 1 } else { pending = next; pendingCount = 1 }
        guard pendingCount >= 2 else { return }
        pendingCount = 0
        latestPhysical = next
        guard isCameraTabActive, !isLocked, interfaceOrientation != next else { return }
        setInterfaceOrientation(next)
    }

    private func setInterfaceOrientation(_ orientation: UIInterfaceOrientation) {
        interfaceOrientation = orientation
        let mask = orientation.orientationMask
        FieldCamAppDelegate.supportedOrientations = mask
        guard let scene = activeWindowScene else { return }
        scene.windows.first(where: { $0.isKeyWindow })?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}

extension UIInterfaceOrientation {
    var orientationMask: UIInterfaceOrientationMask {
        switch self {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .portrait
        }
    }

    /// AVCaptureConnection.videoRotationAngle for an interface in this orientation.
    var captureRotationAngle: CGFloat {
        switch self {
        case .portrait: return 90
        case .portraitUpsideDown: return 270
        case .landscapeLeft: return 180
        case .landscapeRight: return 0
        default: return 90
        }
    }
}

struct ToastView: View {
    let message: ToastMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: message.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(message.style.tint)
            Text(message.text)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.backgroundElevated.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(message.style.tint.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 8)
        .padding(.horizontal, 16)
    }
}
