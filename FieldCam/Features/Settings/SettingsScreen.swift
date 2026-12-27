import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import Photos

struct ChipOption<T: Equatable>: Identifiable {
    let value: T
    let label: String
    var id: String { label }
}

struct ChipSelector<T: Equatable>: View {
    let options: [ChipOption<T>]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options) { option in
                let active = option.value == selection
                Button {
                    selection = option.value
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Text(option.label)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? Theme.onAccent : Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if active {
                                Capsule().fill(Theme.accent)
                            } else {
                                Capsule().fill(Theme.surfaceAlt)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct SettingToggleRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(systemName: icon, tint: isOn ? tint : Theme.textTertiary, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(tint)
                .accessibilityLabel(title)
        }
    }
}

struct SettingsScreen: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var permissions = PermissionsCenter()
    @State private var freeSpaceText = "—"
    @State private var showResetConfirm = false
    @State private var showClearCacheConfirm = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard
                    appearanceCard
                    storageCard
                    permissionsCard
                    bugReportCard
                    aboutCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 36)
            }
            .background(Theme.screenGradient.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                permissions.refresh()
                updateFreeSpace()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    permissions.refresh()
                    updateFreeSpace()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                permissions.refresh()
                updateFreeSpace()
            }
            .confirmationDialog("Reset camera & data preferences?", isPresented: $showResetConfirm, titleVisibility: .visible) {
                Button("Reset preferences", role: .destructive) {
                    settingsStore.resetToDefaults()
                    app.showToast("Preferences reset to defaults", style: .info, icon: "arrow.counterclockwise")
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Recorder toggles, timer, grid, flash, HUD, appearance and other preferences return to their defaults. Captures and the current library are kept.")
            }
        }
    }

    // MARK: Bindings

    private func binding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { settingsStore.settings[keyPath: keyPath] },
            set: { settingsStore.settings[keyPath: keyPath] = $0 }
        )
    }

    private var flashBinding: Binding<FlashSetting> {
        Binding(
            get: { settingsStore.settings.flashSetting },
            set: { settingsStore.settings.flashSetting = $0 }
        )
    }

    // MARK: Header

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 64, height: 64)
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color(hex: 0x1A1200))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("FieldCam")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Camera + geospatial, orientation and motion evidence")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    TagPill(text: "v\(DeviceInfoProvider.current().appVersion)", icon: "app.badge", tint: Theme.accent)
                    TagPill(text: "iPhone 12+ · iOS 17+", icon: "iphone.gen3", tint: Theme.teal)
                }
            }
            Spacer(minLength: 0)
        }
        .cardStyle()
    }

    // MARK: Appearance

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Appearance", subtitle: "System follows your device. Light and Dark apply to the library, data viewer and settings.")
            ChipSelector(
                options: AppAppearance.allCases.map { ChipOption(value: $0, label: $0.label) },
                selection: binding(\.appearance)
            )
            Text("The live camera viewfinder keeps its dark translucent HUD in every mode so controls stay readable over the preview.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: Data recording

    private var dataRecordingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "Data recording", subtitle: "Choose what gets packaged into every capture ZIP. All three can be toggled live from the camera screen too.")
            SettingToggleRow(
                icon: "location.fill",
                tint: Theme.teal,
                title: "GPS location",
                subtitle: "WGS-84 fixes, altitude, speed, course, GeoJSON track and CSV.",
                isOn: binding(\.recordLocation)
            )
            Divider().overlay(Theme.hairline)
            SettingToggleRow(
                icon: "location.north.fill",
                tint: Theme.sky,
                title: "Orientation & bearing",
                subtitle: "Compass heading, roll, pitch, yaw and device posture.",
                isOn: binding(\.recordOrientation)
            )
            Divider().overlay(Theme.hairline)
            SettingToggleRow(
                icon: "waveform.path.ecg",
                tint: Theme.violet,
                title: "Motion sensors",
                subtitle: "User acceleration, gravity, gyroscope, magnetometer, attitude and barometric pressure.",
                isOn: binding(\.recordSensors)
            )
            Divider().overlay(Theme.hairline)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Sensor sample rate")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text("\(AppFormat.fixed(settingsStore.settings.sensorSampleRateHz, decimals: 0)) Hz")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.violet)
                }
                ChipSelector(
                    options: [ChipOption(value: 10.0, label: "10 Hz"), ChipOption(value: 20.0, label: "20 Hz"), ChipOption(value: 50.0, label: "50 Hz")],
                    selection: binding(\.sensorSampleRateHz)
                )
                Text("Motion samples are captured at this rate while the camera tab is active. 20 Hz is a good balance for walking and driving. Pre-roll 1.5 s and post-roll 0.35 s are included around each capture.")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("The camera always launches in Photo mode (the default camera mode). Video is a session toggle on the camera screen: turn it on to record until you tap Stop or storage runs out. It resets to Photo on the next launch.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .cardStyle()
    }

    // MARK: Camera defaults

    private var cameraDefaultsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "Camera controls", subtitle: "Defaults for the viewfinder controls on the Camera tab.")
            SettingToggleRow(
                icon: "moon.stars.fill",
                tint: Theme.violet,
                title: "Night mode (long exposure)",
                subtitle: "Photo mode only. Longer exposure (up to 3 s, hardware-limited) at lower ISO; hold steady.",
                isOn: binding(\.nightModeEnabled)
            )
            Divider().overlay(Theme.hairline)
            SettingToggleRow(
                icon: "grid",
                tint: Theme.teal,
                title: "Rule-of-thirds grid",
                subtitle: "Overlay composition guides on the viewfinder.",
                isOn: binding(\.gridEnabled)
            )
            Divider().overlay(Theme.hairline)
            SettingToggleRow(
                icon: "waveform.badge.magnifyingglass",
                tint: Theme.sky,
                title: "Live data HUD",
                subtitle: "Show live GPS, heading and acceleration readouts over the preview.",
                isOn: binding(\.showLiveHUD)
            )
            Divider().overlay(Theme.hairline)
            SettingToggleRow(
                icon: "iphone.radiowaves.left.and.right",
                tint: Theme.accent,
                title: "Haptic feedback",
                subtitle: "Tactile ticks for shutter, toggles and timers.",
                isOn: binding(\.hapticsEnabled)
            )
            Divider().overlay(Theme.hairline)
            VStack(alignment: .leading, spacing: 7) {
                Text("Video resolution")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                ChipSelector(
                    options: VideoResolution.allCases.map { ChipOption(value: $0, label: $0.label) },
                    selection: binding(\.videoResolution)
                )
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Video frame rate")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                ChipSelector(
                    options: VideoFrameRate.allCases.map { ChipOption(value: $0, label: $0.label) },
                    selection: binding(\.videoFrameRate)
                )
            }
            Text("Video only. If the camera cannot combine the requested resolution and frame rate, it falls back to the closest supported format; the live FPS counter shows what is actually active.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 7) {
                Text("Self-timer")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                ChipSelector(
                    options: [ChipOption(value: 0, label: "Off"), ChipOption(value: 3, label: "3 seconds"), ChipOption(value: 10, label: "10 seconds")],
                    selection: binding(\.timerSeconds)
                )
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Flash")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                ChipSelector(
                    options: [ChipOption(value: FlashSetting.auto, label: "Auto"), ChipOption(value: FlashSetting.on, label: "On"), ChipOption(value: FlashSetting.off, label: "Off")],
                    selection: flashBinding
                )
            }
            Text("In Photo mode flash fires with the capture. In Video mode “On” keeps the torch lit while filming.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            Button {
                showResetConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                    Text("Reset preferences")
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.surfaceAlt, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .cardStyle()
    }

    // MARK: Storage

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Storage", subtitle: "Captures live in Documents/FieldCam and are visible in the Files app.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(icon: "shippingbox.fill", title: "CAPTURE ZIPS", value: AppFormat.bytes(library.totalZipBytes), tint: Theme.accent)
                StatTile(icon: "archivebox.fill", title: "EXPORT ZIPS", value: AppFormat.bytes(library.totalExportBytes), tint: Theme.teal)
                StatTile(icon: "photo.stack.fill", title: "CAPTURES", value: "\(library.records.count)", tint: Theme.sky)
                StatTile(icon: "internaldrive.fill", title: "FREE SPACE", value: freeSpaceText, tint: Theme.violet)
                StatTile(icon: "trash.fill", title: "TEMP FILES", value: AppFormat.bytes(library.cacheUsage.reclaimableBytes), tint: Theme.accent)
            }
            InfoRow(label: "Library folder", value: "Documents/FieldCam", icon: "folder.fill", monospaced: true)
            InfoRow(label: "Archive layout", value: "Captures · Thumbnails · Exports", icon: "square.stack.3d.up.fill")
            if library.cacheUsage.hasPendingRecovery {
                InfoRow(label: "Recovery data", value: "\(library.cacheUsage.pendingRecoveryCount) unfinished · \(AppFormat.bytes(library.cacheUsage.pendingRecoveryBytes)) — kept", icon: "clock.arrow.circlepath")
            }
            SecondaryActionButton(title: "Clear Cache", icon: "trash.slash.fill", tint: Theme.accent, disabled: cacheControlsDisabled) {
                showClearCacheConfirm = true
            }
            .accessibilityIdentifier("settings.clearCache")
            .confirmationDialog("Clear cached temporary files?", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
                Button("Clear Cache") { clearCache(includePendingCaptures: false) }
                if library.cacheUsage.hasPendingRecovery {
                    Button("Clear Cache & Discard Unfinished", role: .destructive) { clearCache(includePendingCaptures: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(clearCacheMessage)
            }
            Text("Clear Cache removes temporary viewer copies, rendered exports, interrupted recording/depth/telemetry files, partial ZIPs, interrupted-analysis archives and orphaned staging. Saved captures, exports and thumbnails are never touched.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var cacheControlsDisabled: Bool {
        library.isSaving || library.isExporting || library.isRecoveringPendingCaptures || library.isClearingCache || app.isCameraCaptureBusy || app.isViewerProcessing
            || (library.cacheUsage.reclaimableBytes == 0 && !library.cacheUsage.hasPendingRecovery)
    }

    private var clearCacheMessage: String {
        let usage = library.cacheUsage
        var message = "This removes \(AppFormat.bytes(usage.reclaimableBytes)) of disposable temporary files. Saved captures, completed exports and thumbnails stay."
        if usage.hasPendingRecovery {
            message += " \(usage.pendingRecoveryCount) unfinished capture snapshot\(usage.pendingRecoveryCount == 1 ? "" : "s") (\(AppFormat.bytes(usage.pendingRecoveryBytes))) will be kept for recovery. Only the destructive option discards them, and that cannot be undone."
        }
        return message
    }

    private func clearCache(includePendingCaptures: Bool) {
        Task { @MainActor in
            let result = await library.clearCache(
                includePendingCaptures: includePendingCaptures,
                foregroundBusy: app.isCameraCaptureBusy || app.isViewerProcessing
            )
            if result.removedBytes > 0 || result.discardedPendingCaptures > 0 {
                let suffix = result.failures.isEmpty ? "" : " Some files could not be removed."
                app.showToast("Removed \(AppFormat.bytes(result.removedBytes))\(suffix)", style: result.failures.isEmpty ? .success : .warning, icon: "trash.fill")
            } else if let failure = result.failures.first {
                app.showToast(failure, style: .warning, icon: "exclamationmark.triangle.fill")
            } else {
                app.showToast("Nothing temporary to clear", style: .info, icon: "trash.fill")
            }
            library.refreshCacheUsage()
        }
    }

    // MARK: Permissions

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Permissions", subtitle: "FieldCam asks only for access used by the toggles you enable.")
            permissionRow(icon: "camera.fill", tint: Theme.accent, title: "Camera", detail: "Viewfinder, photos and video capture", status: PermissionsCenter.text(permissions.cameraStatus), ok: permissions.cameraStatus == .authorized, notRequested: permissions.cameraStatus == .notDetermined)
            Divider().overlay(Theme.hairline)
            permissionRow(icon: "mic.fill", tint: Theme.teal, title: "Microphone", detail: "Audio track for Video mode (optional)", status: PermissionsCenter.text(permissions.microphoneStatus), ok: permissions.microphoneStatus == .authorized, notRequested: permissions.microphoneStatus == .notDetermined)
            Divider().overlay(Theme.hairline)
            permissionRow(icon: "location.fill", tint: Theme.sky, title: "Location", detail: "GPS fixes and compass heading", status: PermissionsCenter.text(permissions.locationStatus), ok: permissions.locationStatus == .authorizedWhenInUse || permissions.locationStatus == .authorizedAlways, notRequested: permissions.locationStatus == .notDetermined)
            Divider().overlay(Theme.hairline)
            permissionRow(icon: "photo.on.rectangle.angled", tint: Theme.violet, title: "Photos (Add Only)", detail: "Export videos and photos to the Photos library", status: PermissionsCenter.text(permissions.photosStatus), ok: permissions.photosStatus == .authorized || permissions.photosStatus == .limited, notRequested: permissions.photosStatus == .notDetermined)
            Divider().overlay(Theme.hairline)
            HStack(alignment: .top, spacing: 10) {
                IconTile(systemName: "waveform.path.ecg", tint: Theme.teal, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Motion sensors")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Accelerometer, gyroscope, magnetometer and barometer are read with CoreMotion while the Camera tab is active. No separate prompt is required.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                SecondaryActionButton(title: "Request Needed", icon: "hand.raised.fill", tint: Theme.teal, disabled: !permissions.hasUndeterminedPermission) {
                    permissions.requestNeededPermissions()
                }
                SecondaryActionButton(title: "iOS Settings", icon: "gearshape.fill", tint: Theme.accent) {
                    permissions.openSystemSettings()
                }
            }
            Text("Denied a permission? Enable it in iOS Settings → FieldCam.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private func permissionRow(icon: String, tint: Color, title: String, detail: String, status: String, ok: Bool, notRequested: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            IconTile(systemName: icon, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            Text(status)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(ok ? Theme.success : (notRequested ? Theme.textTertiary : Theme.danger))
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: Bug reporting

    private var bugReportCard: some View {
        let device = DeviceInfoProvider.current()
        let body = [
            "## What happened?",
            "",
            "",
            "## Steps to reproduce",
            "1. ",
            "",
            "## Expected result",
            "",
            "",
            "---",
            "App: FieldCam \(device.appVersion) (\(device.appBuild))",
            "Device: \(device.model)",
            "System: \(device.systemName) \(device.systemVersion)"
        ].joined(separator: "\n")
        var components = URLComponents(string: "https://github.com/DSH-user-2312/fieldcam/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: "Bug report: "),
            URLQueryItem(name: "body", value: body)
        ]
        let url = components?.url ?? URL(string: "https://github.com/DSH-user-2312/fieldcam/issues/new")!
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Bug reports", subtitle: "Found a problem? Open an issue on the FieldCam GitHub repository with the app and device context filled in.")
            Link(destination: url) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.bubble.fill")
                    Text("Report a Bug")
                    Spacer()
                    Image(systemName: "arrow.up.right.square")
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.reportBug")
            Text("The issue form opens in Safari. Please review the prefilled details and do not include private location coordinates or other sensitive data in the report. FieldCam keeps a bounded local diagnostic log (maximum 64 KB) for unexpected exits; nothing is sent automatically.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    // MARK: About

    private var aboutCard: some View {
        let device = DeviceInfoProvider.current()
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "About & privacy")
            InfoRow(label: "App", value: "FieldCam \(device.appVersion) (\(device.appBuild))", icon: "app.badge")
            InfoRow(label: "Device model", value: device.model, icon: "iphone.gen3")
                .accessibilityIdentifier("settings.deviceModel")
            InfoRow(label: "Target", value: "iPhone 12 and later · iOS 17+", icon: "iphone.gen3")
            InfoRow(label: "Capture format", value: "Schema v\(CaptureBuilder.schemaVersion) · ZIP with manifest + SHA-256", icon: "shippingbox.fill")
            Text("Privacy: all captures stay on this device. FieldCam does not upload anything. Data leaves the app only when you share a ZIP or save media to the Photos library. Each capture records its source and is provenance-labelled in the manifest, README, library card and viewer.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .cardStyle()
    }

    private func updateFreeSpace() {
        library.refreshCacheUsage()
        let url = library.library.rootURL
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage {
            freeSpaceText = AppFormat.bytes(capacity)
            return
        }
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
           let free = attributes[.systemFreeSize] as? NSNumber {
            freeSpaceText = AppFormat.bytes(free.int64Value)
            return
        }
        freeSpaceText = "—"
    }
}
