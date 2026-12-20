import SwiftUI
import UIKit
import AVFoundation

struct CameraScreen: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var model = CameraViewModel()
    @State private var didAttach = false
    @State private var isVisible = false
    @State private var pinchBase: Double?

    private var settings: AppSettings { settingsStore.settings }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    previewContent(size: geo.size)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .contentShape(Rectangle())
                        .gesture(pinchGesture)
                        .simultaneousGesture(simulationTapGesture(size: geo.size))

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
        }
        .background(Color.black)
        .toolbar(.hidden, for: .tabBar)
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
        .onChange(of: settingsStore.settings) { _, newValue in
            guard isVisible, didAttach else { return }
            model.settingsDidChange(newValue)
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

    // MARK: Preview

    @ViewBuilder
    private func previewContent(size: CGSize) -> some View {
        if model.isSimulationActive {
            SimulatedCameraPreview(model: model)
        } else if model.cameraAuthStatus == .authorized && !model.cameraUnavailable {
            CameraPreviewView(session: model.camera.session) { layerPoint, devicePoint in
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
            }
    }

    private func simulationTapGesture(size: CGSize) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                guard model.isSimulationActive else { return }
                let width = max(size.width, 1)
                let height = max(size.height, 1)
                let devicePoint = CGPoint(x: value.location.x / width, y: value.location.y / height)
                model.handlePreviewTap(layerPoint: value.location, devicePoint: devicePoint)
            }
    }

    // MARK: Overlays

    private var overlays: some View {
        ZStack {
            // Readability gradients.
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(0.72), Color.black.opacity(0.0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 190)
                    .allowsHitTesting(false)
                Spacer()
                LinearGradient(colors: [Color.black.opacity(0.0), Color.black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 390)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                topInfoArea
                Spacer(minLength: 8)
                centerStatus
                Spacer(minLength: 8)
                bottomControls
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 6)
        }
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
                    .foregroundStyle(model.isSimulationActive ? Theme.accent : Theme.teal)
                    .lineLimit(1)
                    .accessibilityIdentifier("camera.modeLine")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(model.isSimulationActive ? Theme.accent.opacity(0.5) : Color.white.opacity(0.12), lineWidth: 1)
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
            CameraTopButton(icon: "gearshape.fill") {
                model.pause()
                app.openTab(.settings)
            }
        }
    }

    private var modeLine: String {
        let mode = model.videoEnabled ? "VIDEO" : "PHOTO"
        if model.isSimulationActive { return "\(mode) · SIMULATED" }
        let side = model.cameraPosition == .back ? "REAR" : "FRONT"
        return "\(mode) · \(side)"
    }

    private var topInfoArea: some View {
        ZStack(alignment: .topLeading) {
            HStack {
                LiveDataHUD(model: model, settings: settings)
                Spacer(minLength: 0)
            }
            VStack {
                if model.isRecording || model.isFinalizing {
                    RecordingStatusPill(
                        isRecording: model.isRecording,
                        elapsed: model.recordingElapsed,
                        maxDuration: model.maxRecordingDuration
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
                ProgressView().tint(Theme.accent).scaleEffect(1.2)
                Text("PACKAGING ZIP…")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
        } else if !model.isSimulationActive {
            if model.cameraAuthStatus == .denied || model.cameraAuthStatus == .restricted {
                CameraNoticeCard(
                    icon: "camera.fill",
                    title: "Camera access is off",
                    message: "Allow FieldCam to use the camera in iOS Settings, or switch on Simulator Mode to test with the synthetic camera and sensor feed.",
                    primaryTitle: "Open Settings",
                    primaryAction: openSystemSettings,
                    secondaryTitle: "Enable Simulator Mode",
                    secondaryAction: { settingsStore.settings.simulationEnabled = true }
                )
            } else if model.cameraUnavailable {
                CameraNoticeCard(
                    icon: "camera.fill",
                    title: "No camera available",
                    message: "This device or simulator does not expose a camera. Simulator Mode renders a synthetic camera scene and feeds deterministic GPS, heading and motion data through the real capture pipeline.",
                    primaryTitle: "Enable Simulator Mode",
                    primaryAction: { settingsStore.settings.simulationEnabled = true },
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

    private var bottomControls: some View {
        VStack(spacing: 10) {
            if model.showExposureSlider {
                exposureControl
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            zoomChips

            featureToggleStrip

            HStack {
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

                Spacer()

                ShutterButton(
                    isVideoMode: model.videoEnabled,
                    isRecording: model.isRecording,
                    isBusy: model.isCapturing || model.isFinalizing || model.isStartingRecording,
                    progress: model.maxRecordingDuration > 0 ? model.recordingElapsed / model.maxRecordingDuration : 0,
                    zoomLabel: AppFormat.zoom(model.zoomReadout)
                ) {
                    model.shutterTapped()
                }
                .accessibilityIdentifier("camera.shutter")

                Spacer()

                GlassIconButton(systemName: "arrow.triangle.2.circlepath.camera.fill", tint: .white, size: 52) {
                    model.flipCamera()
                }
                .disabled(model.areControlsLocked && !model.isRecording)
                .opacity(model.areControlsLocked && !model.isRecording ? 0.45 : 1)
                .frame(width: 52, height: 52)
                .accessibilityLabel("Flip camera")
            }
            .padding(.horizontal, 4)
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

// MARK: - Simulated preview

struct SimulatedCameraPreview: View {
    @ObservedObject var model: CameraViewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.125)) { timeline in
            let config = model.activeSimulationConfig
            let image = SimulatedSceneRenderer.image(
                size: CGSize(width: 540, height: 960),
                elapsed: model.simulatedSceneElapsed(at: timeline.date),
                zoom: model.zoomReadout,
                position: model.cameraPosition,
                timestamp: timeline.date,
                exposureBias: model.exposureBias,
                latitude: config.baseLatitude,
                longitude: config.baseLongitude
            )
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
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

struct ShutterButton: View {
    let isVideoMode: Bool
    let isRecording: Bool
    let isBusy: Bool
    let progress: Double
    let zoomLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isVideoMode {
                    Circle()
                        .trim(from: 0, to: max(0.001, min(1.0, progress)))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 94, height: 94)
                        .opacity(isRecording ? 1 : 0.0)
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

struct LiveDataHUD: View {
    @ObservedObject var model: CameraViewModel
    let settings: AppSettings

    private var isVisible: Bool {
        guard settings.showLiveHUD else { return false }
        return settings.recordLocation || settings.recordOrientation || settings.recordSensors
    }

    var body: some View {
        if isVisible {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.isSimulationActive ? Theme.accent : Theme.success)
                        .frame(width: 5, height: 5)
                    Text(model.isSimulationActive ? "LIVE SIM FEED" : "LIVE DATA")
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.72))
                        .accessibilityIdentifier("hud.streamBadge")
                }
                if settings.recordLocation { locationRow }
                if settings.recordOrientation { orientationRow }
                if settings.recordSensors { sensorRow }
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
    let maxDuration: TimeInterval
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
            if isRecording {
                Text("/ \(AppFormat.duration(maxDuration))")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
            }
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
