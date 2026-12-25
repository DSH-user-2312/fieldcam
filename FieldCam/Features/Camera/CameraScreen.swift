import SwiftUI
import UIKit
import AVFoundation
import AVKit

/// Hardware volume-button capture. iOS 18+ uses Apple's SwiftUI camera-capture event modifier;
/// iOS 17.2–17.x uses an equivalent AVCaptureEventInteraction attached to a real view in the
/// hierarchy (the earlier window-only interaction did not receive events on device).
private struct CameraHardwareCaptureModifier: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onCameraCaptureEvent(isEnabled: isEnabled) { event in
                guard event.phase == .ended else { return }
                action()
            }
        } else if #available(iOS 17.2, *) {
            content.background(CaptureEventInteractionView(isEnabled: isEnabled, action: action))
        } else {
            content
        }
    }
}

@available(iOS 17.2, *)
private struct CaptureEventInteractionView: UIViewRepresentable {
    let isEnabled: Bool
    let action: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let interaction = AVCaptureEventInteraction { event in
            guard event.phase == .ended else { return }
            action()
        }
        interaction.isEnabled = isEnabled
        view.addInteraction(interaction)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        for case let interaction as AVCaptureEventInteraction in uiView.interactions {
            interaction.isEnabled = isEnabled
        }
    }
}

struct CameraScreen: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var orientationController: DeviceOrientationController
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var model = CameraViewModel()
    @State private var didAttach = false
    @State private var isVisible = false
    @State private var pinchBase: Double?
    @State private var showCameraControls = false
    @State private var topBarMaxY: CGFloat = 0
    @State private var bottomControlsMinY: CGFloat = .infinity

    private var settings: AppSettings { settingsStore.settings }

    private var isHUDVisible: Bool {
        settings.showLiveHUD && (settings.recordLocation || settings.recordOrientation || settings.recordSensors)
    }

    private var hudPositionXBinding: Binding<Double> {
        Binding(
            get: { settingsStore.settings.hudPositionX },
            set: { settingsStore.settings.hudPositionX = min(1, max(0, $0)) }
        )
    }

    private var hudPositionYBinding: Binding<Double> {
        Binding(
            get: { settingsStore.settings.hudPositionY },
            set: { settingsStore.settings.hudPositionY = min(1, max(0, $0)) }
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    previewContent
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .contentShape(Rectangle())
                        .gesture(pinchGesture)

                    if settings.gridEnabled {
                        GridOverlay()
                            .allowsHitTesting(false)
                    }

                    if let focus = model.focusIndicator {
                        FocusReticleView()
                            .position(focus.point)
                            .id(focus.id)
                            .allowsHitTesting(false)
                    }
                }
            }
            .ignoresSafeArea()

            overlays

            if isLandscapeInterface {
                GeometryReader { geo in
                    shutterButton
                        .position(
                            x: chargingPortIsLeading ? 72 : geo.size.width - 72,
                            y: geo.size.height / 2
                        )
                }
                .ignoresSafeArea()
                .zIndex(5)
            }
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .tabBar)
        .modifier(CameraHardwareCaptureModifier(isEnabled: acceptsCaptureButtonEvents) {
            model.shutterTapped()
        })
        .sheet(isPresented: $showCameraControls) {
            CameraControlsMenu(model: model)
                .environmentObject(settingsStore)
        }
        .onAppear {
            isVisible = true
            if !didAttach {
                didAttach = true
                model.attach(app: app)
            } else {
                model.resume()
            }
        }
        .onDisappear {
            isVisible = false
            if didAttach { model.pause() }
        }
        .onChange(of: settingsStore.settings) { oldValue, newValue in
            guard isVisible, didAttach else { return }
            let affectsCamera = oldValue.flashModeRaw != newValue.flashModeRaw
                || oldValue.timerSeconds != newValue.timerSeconds
                || oldValue.recordLocation != newValue.recordLocation
                || oldValue.recordOrientation != newValue.recordOrientation
                || oldValue.recordSensors != newValue.recordSensors
                || oldValue.sensorSampleRateHz != newValue.sensorSampleRateHz
                || oldValue.videoResolution != newValue.videoResolution
                || oldValue.videoFrameRate != newValue.videoFrameRate
                || oldValue.estimateSpeedWithoutGPS != newValue.estimateSpeedWithoutGPS
                || oldValue.recordLiDARDepth != newValue.recordLiDARDepth
            guard affectsCamera else { return }
            model.settingsDidChange(newValue)
        }
        .onChange(of: orientationController.interfaceOrientation) { _, orientation in
            model.interfaceOrientationDidChange(orientation)
        }
        .onChange(of: scenePhase) { _, phase in
            guard didAttach else { return }
            if phase == .background {
                model.pause()
            } else if phase == .active, isVisible {
                model.resume()
            }
        }
        .alert("FieldCam", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    private var isLandscapeInterface: Bool {
        let orientation = orientationController.interfaceOrientation
        return orientation == .landscapeLeft || orientation == .landscapeRight
    }

    /// UIInterfaceOrientation.landscapeLeft means the home button (charging port) is on the left.
    private var chargingPortIsLeading: Bool {
        orientationController.interfaceOrientation == .landscapeLeft
    }

    private var shutterButton: some View {
        ShutterButton(
            isVideoMode: model.videoEnabled,
            isRecording: model.isRecording,
            isBusy: model.isCapturing || model.isCapturingSnapshot || model.isFinalizing || model.isStartingRecording,
            zoomLabel: AppFormat.zoom(model.zoomReadout)
        ) {
            model.shutterTapped()
        }
        .accessibilityIdentifier("camera.shutter")
    }

    // MARK: Preview

    @ViewBuilder
    private var previewContent: some View {
        if model.cameraAuthStatus == .authorized && !model.cameraUnavailable {
            model.camera.makePreviewView { layerPoint, devicePoint in
                model.handlePreviewTap(layerPoint: layerPoint, devicePoint: devicePoint)
            }
        } else {
            LinearGradient(
                colors: [Color(hex: 0x070C12), Color(hex: 0x0E1720), Color(hex: 0x070A0E)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if pinchBase == nil { pinchBase = model.zoomReadout }
                model.applyPinch(scale: Double(value), baseDisplayZoom: pinchBase ?? model.zoomReadout)
            }
            .onEnded { _ in
                pinchBase = nil
                model.endPinch()
            }
    }

    // MARK: Overlays

    private var overlays: some View {
        ZStack {
            // Readability gradients.
            GeometryReader { geo in
                let topHeight = min(isLandscapeInterface ? 120 : 190, geo.size.height * (isLandscapeInterface ? 0.28 : 0.32))
                let bottomHeight = min(isLandscapeInterface ? 165 : 390, geo.size.height * (isLandscapeInterface ? 0.38 : 0.55))
                VStack(spacing: 0) {
                    LinearGradient(colors: [Color.black.opacity(0.72), Color.black.opacity(0.0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: topHeight)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [Color.black.opacity(0.0), Color.black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                        .frame(height: bottomHeight)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            if isHUDVisible, topBarMaxY > 0, bottomControlsMinY.isFinite {
                GeometryReader { geo in
                    MovableHUD(
                        model: model,
                        settings: settings,
                        overlaySize: geo.size,
                        topBound: topBarMaxY,
                        bottomBound: bottomControlsMinY,
                        positionX: hudPositionXBinding,
                        positionY: hudPositionYBinding
                    )
                }
            }

            VStack(spacing: 0) {
                topBar
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: CameraTopBarBottomKey.self,
                                value: proxy.frame(in: .named("cameraOverlay")).maxY
                            )
                        }
                    )
                topInfoArea
                Spacer(minLength: 8)
                centerStatus
                Spacer(minLength: 8)
                bottomControls
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: CameraBottomControlsTopKey.self,
                                value: proxy.frame(in: .named("cameraOverlay")).minY
                            )
                        }
                    )
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 6)
        }
        .coordinateSpace(name: "cameraOverlay")
        .onPreferenceChange(CameraTopBarBottomKey.self) { topBarMaxY = $0 }
        .onPreferenceChange(CameraBottomControlsTopKey.self) { bottomControlsMinY = $0 }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("FIELDCAM")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(1.6)
                    .foregroundStyle(.white)
                Text(modeLine)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(model.isSimulatedSource ? Theme.accent : Theme.teal)
                    .lineLimit(1)
                    .accessibilityIdentifier("camera.modeLine")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(model.isSimulatedSource ? Theme.accent.opacity(0.5) : Color.white.opacity(0.12), lineWidth: 1)
            )

            Spacer(minLength: 4)

            CameraTopButton(icon: model.flashMode.icon, tint: model.flashMode == .off ? .white.opacity(0.85) : Theme.accent, isActive: model.flashMode != .off) {
                model.cycleFlash()
            }
            .disabled(model.isRecording)
            CameraTopButton(icon: "timer", tint: model.timerSeconds > 0 ? Theme.accent : .white, caption: model.timerSeconds > 0 ? "\(model.timerSeconds)s" : nil, isActive: model.timerSeconds > 0) {
                model.cycleTimer()
            }
            .disabled(model.isRecording)
            CameraTopButton(icon: "sun.max.fill", tint: model.showExposureSlider ? Theme.accent : .white, isActive: model.showExposureSlider) {
                model.toggleExposureSlider()
            }
            .accessibilityLabel("Exposure compensation")
            .accessibilityIdentifier("camera.exposureButton")
            CameraTopButton(icon: "ellipsis.circle.fill") {
                showCameraControls = true
            }
            .accessibilityLabel("Camera controls menu")
            .accessibilityIdentifier("camera.controlsMenu")
            CameraTopButton(icon: "gearshape.fill") {
                model.pause()
                app.openTab(.settings)
            }
        }
    }

    // MARK: Hardware capture button

    private var acceptsCaptureButtonEvents: Bool {
        guard isVisible, didAttach else { return false }
        return !model.isCapturing && !model.isFinalizing && !model.isStartingRecording
    }

    private var modeLine: String {
        let mode = model.videoEnabled ? "VIDEO" : "PHOTO"
        if model.isSimulatedSource { return "\(mode) · SIMULATED" }
        let side = model.cameraPosition == .back ? "REAR" : "FRONT"
        let night = (!model.videoEnabled && settings.nightModeEnabled) ? " · NIGHT" : ""
        return "\(mode) · \(side)\(night)"
    }

    private var topInfoArea: some View {
        ZStack(alignment: .topLeading) {
            if isHUDVisible {
                LiveDataHUD(model: model, settings: settings)
                    .hidden()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack {
                if model.isRecording || model.isFinalizing {
                    RecordingStatusPill(
                        isRecording: model.isRecording,
                        elapsed: model.recordingElapsed
                    )
                } else if model.isCapturing || model.isStartingRecording {
                    HStack(spacing: 6) {
                        ProgressView().tint(.white).scaleEffect(0.7)
                        Text(model.isStartingRecording ? "STARTING RECORDING…" : "CAPTURING…")
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                }
            }
            .frame(maxWidth: .infinity)
            HStack {
                Spacer()
                CameraLiveMetricsView(camera: model.camera, showFPS: model.videoEnabled)
            }
        }
        .padding(.top, 10)
    }

    @ViewBuilder
    private var centerStatus: some View {
        if let count = model.countdown {
            VStack(spacing: 10) {
                Text("\(count)")
                    .font(.system(size: 108, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
                    .id(count)
                    .transition(.scale.combined(with: .opacity))
                Text("Tap the shutter to cancel")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        } else if model.isBusySaving {
            VStack(spacing: 10) {
                if let progress = library.saveProgress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Theme.accent)
                        .frame(width: 172)
                } else {
                    ProgressView().tint(Theme.accent).scaleEffect(1.2)
                }
                Text(library.saveProgress.map { "PACKAGING ZIP… \(Int(($0 * 100).rounded()))%" } ?? "PACKAGING ZIP…")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
        } else {
            if model.cameraAuthStatus == .denied || model.cameraAuthStatus == .restricted {
                CameraNoticeCard(
                    icon: "camera.fill",
                    title: "Camera access is off",
                    message: "Allow FieldCam to use the camera in iOS Settings.",
                    primaryTitle: "Open Settings",
                    primaryAction: openSystemSettings,
                    secondaryTitle: nil,
                    secondaryAction: nil
                )
            } else if model.cameraUnavailable {
                CameraNoticeCard(
                    icon: "camera.fill",
                    title: "No camera available",
                    message: "This device does not expose a camera. FieldCam needs camera hardware to capture.",
                    primaryTitle: "Open Settings",
                    primaryAction: openSystemSettings,
                    secondaryTitle: nil,
                    secondaryAction: nil
                )
            } else if !model.cameraReady {
                VStack(spacing: 10) {
                    ProgressView().tint(Theme.accent).scaleEffect(1.15)
                    Text(model.cameraAuthStatus == .notDetermined ? "Requesting camera access…" : "Starting camera…")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
            }
        }
    }

    @ViewBuilder
    private var bottomControls: some View {
        VStack(spacing: 10) {
            if model.showExposureSlider {
                exposureControl
                    .frame(maxWidth: isLandscapeInterface ? 360 : .infinity)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isLandscapeInterface {
                // Keep the middle of a wide viewfinder clear: zoom and Photo/Video share
                // one rail with the Library and Flip/snapshot buttons.
                HStack(spacing: 10) {
                    libraryButton
                    Spacer(minLength: 6)
                    zoomChips
                    cameraModeSlider
                        .frame(width: 190)
                    Spacer(minLength: 6)
                    flipOrSnapshotButton
                }
                .padding(.horizontal, 4)
            } else {
                zoomChips
                cameraModeSlider
                    .frame(maxWidth: 220)
                HStack {
                    libraryButton
                    Spacer()
                    shutterButton
                    Spacer()
                    flipOrSnapshotButton
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private var cameraModeSlider: some View {
        CameraModeSlider(
            videoEnabled: model.videoEnabled,
            disabled: model.areControlsLocked
        ) { enabled in
            model.setVideoEnabled(enabled)
        }
    }

    private var libraryButton: some View {
        Button {
            model.pause()
            app.openTab(.library)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(.ultraThinMaterial)
                if let url = library.latestThumbnailURL {
                    LocalThumbnailView(url: url, kind: library.records.first?.kind ?? .photo, cornerRadius: 15)
                        .frame(width: 52, height: 52)
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open capture library")
        .accessibilityIdentifier("camera.openLibrary")
    }

    @ViewBuilder
    private var flipOrSnapshotButton: some View {
        if model.isRecording {
            GlassIconButton(systemName: "camera.fill", tint: .white, size: 52) {
                model.captureSnapshotDuringRecording()
            }
            .disabled(model.isCapturingSnapshot || model.isFinalizing)
            .accessibilityLabel("Take photo while recording")
            .accessibilityIdentifier("camera.snapshotDuringRecording")
            .frame(width: 52, height: 52)
        } else {
            GlassIconButton(systemName: "arrow.triangle.2.circlepath.camera.fill", tint: .white, size: 52) {
                model.flipCamera()
            }
            .disabled(model.areControlsLocked)
            .opacity(model.areControlsLocked ? 0.45 : 1)
            .frame(width: 52, height: 52)
            .accessibilityLabel("Flip camera")
        }
    }

    private var exposureControl: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.min.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            Slider(
                value: Binding(get: { model.exposureBias }, set: { model.setExposureBias($0) }),
                in: -2.0...2.0,
                step: 0.25
            )
            .tint(Theme.accent)
            Text(AppFormat.signed(model.exposureBias, decimals: 1) + " EV")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 58, alignment: .trailing)
            Button("Reset") {
                model.setExposureBias(0)
            }
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.8))
    }

    private var zoomChips: some View {
        HStack(spacing: 5) {
            ForEach(model.zoomChips, id: \.self) { chip in
                let selected = model.selectedLensChip.map { abs($0 - chip) < 0.04 } ?? false
                Button {
                    model.selectZoomChip(chip)
                } label: {
                    Text(AppFormat.chipZoom(chip) + "×")
                        .font(.system(size: chatFontSize(for: chip, selected: selected), weight: .bold, design: .rounded))
                        .foregroundStyle(selected ? Color(hex: 0x1A1200) : Color.white)
                        .frame(width: chip < 1 ? 46 : 40, height: 30)
                        .background {
                            if selected {
                                Capsule().fill(Theme.accent)
                            } else {
                                Capsule().fill(Color.black.opacity(0.30))
                            }
                        }
                        .overlay(
                            Capsule().stroke(selected ? Color.clear : Color.white.opacity(0.16), lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
                .disabled(model.areControlsLocked)
                .accessibilityLabel("Zoom \(AppFormat.chipZoom(chip)) times")
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
    }

    private func chatFontSize(for chip: Double, selected: Bool) -> CGFloat {
        selected ? 13 : 12
    }

    private var featureToggleStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FeatureToggleChip(title: "GPS", icon: "location.fill", tint: Theme.teal, isOn: gpsBinding, disabled: model.areControlsLocked)
                FeatureToggleChip(title: "Heading", icon: "location.north.fill", tint: Theme.sky, isOn: orientationBinding, disabled: model.areControlsLocked)
                FeatureToggleChip(title: "Sensors", icon: "waveform.path.ecg", tint: Theme.violet, isOn: sensorsBinding, disabled: model.areControlsLocked)
                FeatureToggleChip(title: "Video", icon: "video.fill", tint: Theme.danger, isOn: Binding(get: { model.videoEnabled }, set: { model.setVideoEnabled($0) }), disabled: model.areControlsLocked)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private var gpsBinding: Binding<Bool> {
        Binding(get: { settingsStore.settings.recordLocation }, set: { settingsStore.settings.recordLocation = $0 })
    }

    private var orientationBinding: Binding<Bool> {
        Binding(get: { settingsStore.settings.recordOrientation }, set: { settingsStore.settings.recordOrientation = $0 })
    }

    private var sensorsBinding: Binding<Bool> {
        Binding(get: { settingsStore.settings.recordSensors }, set: { settingsStore.settings.recordSensors = $0 })
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Camera controls menu

/// Compact 3-column camera controls menu (camera-app style). All camera shortcut settings live
/// here so they do not also need duplicate switches in the Settings tab.
private struct CameraControlsMenu: View {
    @ObservedObject var model: CameraViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    private var settings: AppSettings { settingsStore.settings }
    private var locked: Bool { model.areControlsLocked }

    private var lidarDepthValue: String {
        guard settings.recordLiDARDepth else { return "Off" }
        guard model.videoEnabled else { return "Video only" }
        return model.lidarDepthAvailable ? "On" : "Unavailable"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Tap a tile to toggle a control or cycle its value. Changes apply live to the camera.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        CameraControlTile(title: "Flash", icon: model.flashMode.icon, value: model.flashMode.label, tint: Theme.accent, isOn: model.flashMode != .off, disabled: locked) { model.cycleFlash() }
                        CameraControlTile(title: "Timer", icon: "timer", value: model.timerSeconds == 0 ? "Off" : "\(model.timerSeconds)s", tint: Theme.accent, isOn: model.timerSeconds > 0, disabled: locked) { model.cycleTimer() }
                        CameraControlTile(title: "Night mode", icon: "moon.stars.fill", value: settings.nightModeEnabled ? "On" : "Off", tint: Theme.violet, isOn: settings.nightModeEnabled, disabled: locked) { toggle(\.nightModeEnabled) }
                        CameraControlTile(title: "Grid", icon: "grid", value: settings.gridEnabled ? "On" : "Off", tint: Theme.teal, isOn: settings.gridEnabled, disabled: locked) { toggle(\.gridEnabled) }
                        CameraControlTile(title: "Live HUD", icon: "waveform.badge.magnifyingglass", value: settings.showLiveHUD ? "On" : "Off", tint: Theme.sky, isOn: settings.showLiveHUD, disabled: locked) { toggle(\.showLiveHUD) }
                        CameraControlTile(title: "Haptics", icon: "iphone.radiowaves.left.and.right", value: settings.hapticsEnabled ? "On" : "Off", tint: Theme.accent, isOn: settings.hapticsEnabled, disabled: locked) { toggle(\.hapticsEnabled) }
                        CameraControlTile(title: "GPS", icon: "location.fill", value: settings.recordLocation ? "On" : "Off", tint: Theme.teal, isOn: settings.recordLocation, disabled: locked) { toggle(\.recordLocation) }
                        CameraControlTile(title: "Heading", icon: "location.north.fill", value: settings.recordOrientation ? "On" : "Off", tint: Theme.sky, isOn: settings.recordOrientation, disabled: locked) { toggle(\.recordOrientation) }
                        CameraControlTile(title: "Sensors", icon: "waveform.path.ecg", value: settings.recordSensors ? "On" : "Off", tint: Theme.violet, isOn: settings.recordSensors, disabled: locked) { toggle(\.recordSensors) }
                        CameraControlTile(title: "Est. speed", icon: "figure.walk.motion", value: settings.estimateSpeedWithoutGPS ? "On" : "Off", tint: Theme.accent, isOn: settings.estimateSpeedWithoutGPS, disabled: locked) { toggle(\.estimateSpeedWithoutGPS) }
                        CameraControlTile(title: "LiDAR depth", icon: "cube.transparent", value: lidarDepthValue, tint: Theme.teal, isOn: settings.recordLiDARDepth, disabled: locked) { toggle(\.recordLiDARDepth) }
                        CameraControlTile(title: "Resolution", icon: "aspectratio", value: settings.videoResolution.label, tint: Theme.sky, isOn: true, disabled: locked) { cycleVideoResolution() }
                        CameraControlTile(title: "Frame rate", icon: "speedometer", value: settings.videoFrameRate.label, tint: Theme.accent, isOn: true, disabled: locked) { cycleVideoFrameRate() }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Sensor sample rate")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        ChipSelector(
                            options: [ChipOption(value: 10.0, label: "10 Hz"), ChipOption(value: 20.0, label: "20 Hz"), ChipOption(value: 50.0, label: "50 Hz")],
                            selection: Binding(get: { settingsStore.settings.sensorSampleRateHz }, set: { settingsStore.settings.sensorSampleRateHz = $0 })
                        )
                        .disabled(locked)
                    }
                    Text("Photo/Video mode uses the slider above the shutter. These controls replace the duplicated switches in Settings; export and appearance preferences remain in Settings.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Est. speed is an optional Core Motion pedometer estimate for walking and running. It is coarse, independent of GPS, not a general device velocity, and may become unavailable while stationary or in vehicles.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("LiDAR depth is optional and records with video only, using the back wide camera on supported iPhones. It writes timestamped depth frames to separate data/depth files in the capture ZIP and never changes the movie. It is unavailable without LiDAR, in Photo mode, or on other cameras/lenses.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("FieldCam Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func toggle(_ keyPath: WritableKeyPath<AppSettings, Bool>) {
        settingsStore.settings[keyPath: keyPath].toggle()
    }

    private func cycleVideoResolution() {
        let options = VideoResolution.allCases
        let current = options.firstIndex(of: settings.videoResolution) ?? 0
        settingsStore.settings.videoResolution = options[(current + 1) % options.count]
    }

    private func cycleVideoFrameRate() {
        let options = VideoFrameRate.allCases
        let current = options.firstIndex(of: settings.videoFrameRate) ?? 0
        settingsStore.settings.videoFrameRate = options[(current + 1) % options.count]
    }
}

private struct CameraControlTile: View {
    let title: String
    let icon: String
    let value: String
    let tint: Color
    let isOn: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(isOn ? tint : Theme.textSecondary)
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(value)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(isOn ? tint : Theme.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 86)
            .padding(.horizontal, 4)
            .background((isOn ? tint.opacity(0.14) : Theme.surfaceAlt.opacity(0.7)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isOn ? tint.opacity(0.45) : Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel("\(title), \(value)")
    }
}

// MARK: - Camera controls

struct CameraTopButton: View {
    let icon: String
    var tint: Color = .white
    var caption: String?
    var isActive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().stroke(isActive ? Theme.accent.opacity(0.65) : Color.white.opacity(0.14), lineWidth: 1)
                VStack(spacing: 0) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                    if let caption {
                        Text(caption)
                            .font(.system(size: 7, weight: .heavy, design: .rounded))
                            .foregroundStyle(tint)
                    }
                }
            }
            .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
    }
}

/// Two-position Photo/Video mode slider, replacing the removed Video toggle tile.
private struct CameraModeSlider: View {
    let videoEnabled: Bool
    let disabled: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.38))
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: half)
                    .offset(x: videoEnabled ? half : 0)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: videoEnabled)
                HStack(spacing: 0) {
                    Text("PHOTO")
                        .foregroundStyle(videoEnabled ? Color.white.opacity(0.65) : Color(hex: 0x1A1200))
                        .frame(maxWidth: .infinity)
                    Text("VIDEO")
                        .foregroundStyle(videoEnabled ? Color(hex: 0x1A1200) : Color.white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                }
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .tracking(0.6)
                .allowsHitTesting(false)
            }
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                guard !disabled else { return }
                let next = value.location.x >= half
                if next != videoEnabled {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onChange(next)
                }
            })
            .opacity(disabled ? 0.55 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Camera mode")
            .accessibilityIdentifier("camera.modeSlider")
            .accessibilityValue(videoEnabled ? "Video" : "Photo")
            .accessibilityAdjustableAction { direction in
                guard !disabled else { return }
                let next: Bool
                switch direction {
                case .increment: next = true
                case .decrement: next = false
                @unknown default: return
                }
                if next != videoEnabled { onChange(next) }
            }
        }
        .frame(height: 42)
    }
}

struct ShutterButton: View {
    let isVideoMode: Bool
    let isRecording: Bool
    let isBusy: Bool
    let zoomLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isVideoMode && isRecording {
                    Circle()
                        .stroke(Theme.accent.opacity(0.85), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [4, 7]))
                        .frame(width: 94, height: 94)
                        .rotationEffect(.degrees(isRecording ? 360 : 0))
                        .animation(.linear(duration: 8).repeatForever(autoreverses: false), value: isRecording)
                }
                Circle()
                    .stroke(Color.white.opacity(0.95), lineWidth: 4)
                    .frame(width: 82, height: 82)
                if isVideoMode {
                    Circle()
                        .fill(Theme.danger)
                        .frame(width: 64, height: 64)
                    if isRecording {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 26, height: 26)
                    }
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 66, height: 66)
                }
                if isBusy && !isRecording {
                    Circle()
                        .fill(Color.black.opacity(isVideoMode ? 0.35 : 0.22))
                        .frame(width: 64, height: 64)
                    ProgressView()
                        .tint(isVideoMode ? .white : .black)
                }
            }
            .frame(width: 100, height: 100)
            .scaleEffect(isRecording ? 0.95 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isRecording)
        }
        .buttonStyle(.plain)
        .disabled(isBusy && !isRecording)
        .accessibilityLabel(isRecording ? "Stop recording" : (isVideoMode ? "Record video" : "Take photo"))
        .accessibilityValue("Zoom \(zoomLabel)")
    }
}

struct FeatureToggleChip: View {
    let title: String
    let icon: String
    let tint: Color
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        Button {
            guard !disabled else { return }
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                isOn.toggle()
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Circle()
                    .fill(isOn ? tint : Color.white.opacity(0.22))
                    .frame(width: 5, height: 5)
            }
            .foregroundStyle(isOn ? tint : Color.white.opacity(0.62))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                if isOn {
                    Capsule().fill(tint.opacity(0.18))
                } else {
                    Capsule().fill(Color.black.opacity(0.36))
                }
            }
            .overlay(
                Capsule().stroke(isOn ? tint.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1)
            )
            .opacity(disabled ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel("\(title) recording")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - HUD and status

private struct CameraTopBarBottomKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct CameraBottomControlsTopKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

private struct MovableHUDSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Draggable live-data HUD. Its normalized top-left position is stored in AppSettings so it
/// survives tab switches and resets with the other camera preferences. Movement is clamped to
/// the viewfinder region between the top bar and the bottom camera controls.
private struct MovableHUD: View {
    @ObservedObject var model: CameraViewModel
    let settings: AppSettings
    let overlaySize: CGSize
    let topBound: CGFloat
    let bottomBound: CGFloat
    @Binding var positionX: Double
    @Binding var positionY: Double

    @State private var hudSize: CGSize = .zero
    @GestureState private var dragTranslation: CGSize = .zero

    private let horizontalPadding: CGFloat = 16
    private let verticalPadding: CGFloat = 10

    private var usableMinX: CGFloat { horizontalPadding }
    private var usableMaxX: CGFloat { max(usableMinX, overlaySize.width - horizontalPadding - hudSize.width) }
    private var usableMinY: CGFloat { max(horizontalPadding, topBound + verticalPadding) }
    private var usableMaxY: CGFloat { max(usableMinY, bottomBound - verticalPadding - hudSize.height) }

    private var storedOrigin: CGPoint {
        CGPoint(
            x: usableMinX + clampFraction(positionX) * (usableMaxX - usableMinX),
            y: usableMinY + clampFraction(positionY) * (usableMaxY - usableMinY)
        )
    }

    private var dragOrigin: CGPoint {
        CGPoint(
            x: min(max(storedOrigin.x + dragTranslation.width, usableMinX), usableMaxX),
            y: min(max(storedOrigin.y + dragTranslation.height, usableMinY), usableMaxY)
        )
    }

    var body: some View {
        LiveDataHUD(model: model, settings: settings)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: MovableHUDSizeKey.self, value: proxy.size)
                }
            )
            .onPreferenceChange(MovableHUDSizeKey.self) { size in
                hudSize = size
            }
            .offset(x: dragOrigin.x, y: dragOrigin.y)
            .highPriorityGesture(dragGesture)
            .onTapGesture(count: 2, perform: resetPosition)
            .accessibilityHint("Drag to reposition the live data HUD. Double-tap to reset its position.")
            .accessibilityAction(named: "Reset HUD position") { resetPosition() }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .updating($dragTranslation) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                let x = min(max(storedOrigin.x + value.translation.width, usableMinX), usableMaxX)
                let y = min(max(storedOrigin.y + value.translation.height, usableMinY), usableMaxY)
                let xSpan = usableMaxX - usableMinX
                let ySpan = usableMaxY - usableMinY
                if xSpan > 0.5 { positionX = Double((x - usableMinX) / xSpan) }
                if ySpan > 0.5 { positionY = Double((y - usableMinY) / ySpan) }
            }
    }

    private func resetPosition() {
        positionX = 0
        positionY = 0
    }

    private func clampFraction(_ value: Double) -> CGFloat {
        CGFloat(min(max(value, 0), 1))
    }
}

struct CameraLiveMetricsView: View {
    @ObservedObject var camera: CameraController
    let showFPS: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if showFPS {
                Text("FPS \(camera.videoFrameRate)")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("camera.fpsCounter")
            }
            if let luminance = camera.luminance {
                Text("LIGHT \(Int((luminance * 100).rounded()))%")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.82))
                    .accessibilityIdentifier("camera.luminance")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
        .accessibilityElement(children: .contain)
    }
}

struct LiveDataHUD: View {
    @ObservedObject var model: CameraViewModel
    let settings: AppSettings

    private var isVisible: Bool {
        guard settings.showLiveHUD else { return false }
        return settings.recordLocation || settings.recordOrientation || settings.recordSensors || settings.estimateSpeedWithoutGPS
    }

    var body: some View {
        if isVisible {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.isSimulatedSource ? Theme.accent : Theme.success)
                        .frame(width: 5, height: 5)
                    Text(model.isSimulatedSource ? "LIVE SIM FEED" : "LIVE DATA")
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.72))
                        .accessibilityIdentifier("hud.streamBadge")
                    Spacer(minLength: 8)
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .accessibilityHidden(true)
                }
                if settings.recordLocation { locationRow; gpsSpeedRow }
                if settings.recordOrientation { orientationRow }
                if settings.recordSensors { sensorRow }
                if settings.estimateSpeedWithoutGPS { estimatedSpeedRow }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: 244, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
            )
        }
    }

    private var locationRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.teal)
                .frame(width: 12)
            if let loc = model.live.location {
                Text("\(String(format: "%.5f", loc.latitude)), \(String(format: "%.5f", loc.longitude))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("hud.location")
                Spacer(minLength: 0)
                Text(String(format: "±%.0fm", max(0, loc.horizontalAccuracy)))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            } else {
                Text("Waiting for GPS fix")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
            }
        }
    }

    /// GPS speed stays in its own HUD line and is never merged with the pedometer estimate.
    private var gpsSpeedRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "speedometer")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.teal)
                .frame(width: 12)
            if let location = model.live.location, location.speed >= 0 {
                Text(String(format: "GPS speed %.2f m/s", location.speed))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("hud.gpsSpeed")
            } else {
                Text("GPS speed —")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
                    .accessibilityIdentifier("hud.gpsSpeed")
            }
            Spacer(minLength: 0)
        }
    }

    /// A deliberately explicit, separate source label: this is not GPS speed and not a general
    /// device velocity. Pedometer output is a coarse walking/running estimate.
    private var estimatedSpeedRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "figure.walk.motion")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 12)
            Text(estimatedSpeedHUDText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .accessibilityIdentifier("hud.estimatedSpeed")
            Spacer(minLength: 0)
        }
    }

    private var estimatedSpeedHUDText: String {
        switch model.estimatedVelocityStatus {
        case .tracking:
            if let sample = model.estimatedVelocity {
                return String(format: "EST WALK/RUN %.2f m/s · PEDOMETER · COARSE", sample.speedMetersPerSecond)
            }
            return "EST WALK/RUN speed · waiting for steps"
        case .waiting: return "EST WALK/RUN speed · waiting for steps"
        case .stale: return "EST WALK/RUN speed · no recent steps"
        case .unavailable: return "EST WALK/RUN speed · pedometer unavailable"
        case .off: return "EST WALK/RUN speed · off"
        }
    }

    private var orientationRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.sky)
                .frame(width: 12)
            if let orientation = model.live.orientation {
                let heading = model.live.heading?.trueHeading ?? orientation.trueHeadingDegrees ?? orientation.magneticHeadingDegrees ?? orientation.yawDegrees
                Text("HDG \(Int(heading.rounded()))°  R \(AppFormat.signed(orientation.rollDegrees, decimals: 0))°  P \(Int(orientation.pitchDegrees.rounded()))°")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .accessibilityIdentifier("hud.heading")
            } else if let heading = model.live.heading {
                Text("HDG \(Int((heading.trueHeading ?? heading.magneticHeading).rounded()))°  Attitude waiting")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            } else {
                Text("Waiting for heading")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
            }
            Spacer(minLength: 0)
        }
    }

    private var sensorRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.violet)
                .frame(width: 12)
            if let motion = model.live.motion {
                let pressure = motion.pressureHectopascals.map { String(format: "%.1f hPa", $0) } ?? "no barometer"
                Text(String(format: "ACC %.2fg  ROT %.2f rad/s  %@", motion.userAccelerationMagnitudeG, motion.rotationRateMagnitudeRadS, pressure))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.66)
                    .accessibilityIdentifier("hud.motion")
            } else {
                Text("Waiting for motion sensors")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
            }
            Spacer(minLength: 0)
        }
    }
}

struct RecordingStatusPill: View {
    let isRecording: Bool
    let elapsed: TimeInterval
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isRecording ? Theme.danger : Theme.accent)
                .frame(width: 8, height: 8)
                .scaleEffect(isRecording && pulse ? 1.35 : 1.0)
                .opacity(isRecording && pulse ? 0.55 : 1.0)
                .animation(isRecording ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default, value: pulse)
            Text(isRecording ? "REC \(AppFormat.clock(elapsed))" : "SAVING CLIP…")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke((isRecording ? Theme.danger : Theme.accent).opacity(0.5), lineWidth: 1))
        .onAppear { pulse = true }
        .onChange(of: isRecording) { _, _ in pulse = true }
    }
}

// MARK: - Notice cards

struct CameraNoticeCard: View {
    let icon: String
    let title: String
    let message: String
    let primaryTitle: String
    let primaryAction: () -> Void
    let secondaryTitle: String?
    let secondaryAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.16)).frame(width: 56, height: 56)
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                Button(action: primaryAction) {
                    Text(primaryTitle)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x1A1200))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                if let secondaryTitle, let secondaryAction {
                    Button(action: secondaryAction) {
                        Text(secondaryTitle)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.teal)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Theme.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.teal.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 320)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}

// MARK: - Reticle and grid

struct FocusReticleView: View {
    @State private var scale: CGFloat = 1.35
    @State private var opacity: Double = 0.4

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Theme.accent, lineWidth: 2)
                .frame(width: 68, height: 68)
            Circle()
                .fill(Theme.accent)
                .frame(width: 4, height: 4)
        }
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        .scaleEffect(scale)
        .opacity(opacity)
        .onAppear {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) {
                scale = 1.0
                opacity = 1.0
            }
        }
        .allowsHitTesting(false)
    }
}

struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                for index in 1...2 {
                    let x = w * CGFloat(index) / 3.0
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(index) / 3.0
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(Color.white.opacity(0.22), lineWidth: 0.6)
        }
    }
}