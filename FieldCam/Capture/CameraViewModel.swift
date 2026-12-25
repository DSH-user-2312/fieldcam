import Foundation
import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import Combine
import ImageIO

struct FocusIndicator: Equatable {
    let id: UUID
    let point: CGPoint
    let locked: Bool
}

@MainActor
final class CameraViewModel: ObservableObject {
    let camera = CameraController()
    private let locationTracker = LocationTracker()
    private let motionTracker = MotionTracker()
    private let estimatedVelocityTracker = EstimatedVelocityTracker()
    private let sampleStore = CaptureSampleStore(retentionSeconds: 180)
    /// Disk-backed sample log for the active video recording. The live buffer above stays bounded.
    private var telemetryRecorder: CaptureTelemetryRecorder?

    private var app: AppEnvironment?
    private var isAttached = false
    private var isActive = false
    private var motionTrackerRunning = false
    private var estimatedVelocityTrackerRunning = false

    // MARK: Published UI state

    /// Photo (false) is the default camera mode. It is never persisted, so every launch starts in Photo mode.
    @Published var videoEnabled = false
    @Published var live = SensorSnapshot()
    @Published var cameraAuthStatus: AVAuthorizationStatus = .notDetermined
    @Published var cameraReady = false
    @Published var cameraUnavailable = false
    @Published var flashMode: FlashSetting = .auto
    @Published var timerSeconds: Int = 0
    @Published var exposureBias: Double = 0
    @Published var showExposureSlider = false
    @Published var isRecording = false
    @Published var recordingElapsed: TimeInterval = 0
    @Published var isFinalizing = false
    @Published var isCapturing = false
    @Published var isCapturingSnapshot = false
    @Published var countdown: Int?
    @Published var alertMessage: String?
    @Published var focusIndicator: FocusIndicator?
    @Published var zoomReadout: Double = 1.0
    @Published var selectedLensChip: Double? = 1.0
    @Published var zoomChips: [Double] = [1.0, 2.0, 3.0]
    @Published var cameraPosition: CameraPosition = .back
    @Published var cameraLens: CameraLens = .wide
    /// Latest independent GPS-free speed estimate (Core Motion pedometer; coarse).
    @Published private(set) var estimatedVelocity: EstimatedVelocitySample?
    @Published private(set) var estimatedVelocityStatus: EstimatedVelocityStatus = .off
    /// True only while the configured back-wide video camera actually delivers LiDAR depth.
    @Published private(set) var lidarDepthAvailable = false

    // MARK: Private runtime state

    private var activeCountdownTask: Task<Void, Never>?
    private var focusTask: Task<Void, Never>?
    private var pendingLensSwitchTask: Task<Void, Never>?
    private var pendingLensSwitchDirection = 0
    private var pendingLensSwitchTarget: Double?
    private var recordingTimer: Timer?
    private var activeRecordingStart: Date?
    private var activeRecordingOptions: CaptureOptions?
    private var activeRecordingCameraInfo: CameraInfo?
    private(set) var isStartingRecording = false
    private var pendingPauseAfterRecording = false
    private var storageTickCounter = 0
    private var holdsIdleTimer = false

    private var pendingPhotoShutterDate: Date?
    private var pendingPhotoCameraInfo: CameraInfo?
    private var pendingPhotoNightMode = false

    private var currentSettings: AppSettings {
        app?.settingsStore.settings ?? AppSettings()
    }

    /// Provenance comes from the active device backend, not from a runtime simulation switch.
    var captureSource: CaptureSource { CaptureOrigin.source }
    var isSimulatedSource: Bool { captureSource == .simulated }

    var areControlsLocked: Bool {
        isRecording || isStartingRecording || isFinalizing || isCapturing || isCapturingSnapshot || countdown != nil
    }

    var isBusySaving: Bool {
        isFinalizing && !isRecording
    }

    /// Keep the screen awake for the whole recording/finalization window so iOS does not
    /// dim or auto-lock the phone while FieldCam is still capturing or assembling the ZIP.
    private var shouldHoldScreenAwake: Bool {
        isActive && (isStartingRecording || isRecording || isFinalizing)
    }

    private func refreshScreenAwakeState() {
        app?.isCameraCaptureBusy = isStartingRecording || isRecording || isFinalizing || isCapturing || isCapturingSnapshot
        let shouldHold = shouldHoldScreenAwake
        guard holdsIdleTimer != shouldHold else { return }
        holdsIdleTimer = shouldHold
        UIApplication.shared.isIdleTimerDisabled = shouldHold
    }

    // MARK: Attach and lifecycle

    func attach(app: AppEnvironment) {
        guard !isAttached else { return }
        self.app = app
        isAttached = true
        let settings = app.settingsStore.settings
        flashMode = settings.flashSetting
        timerSeconds = settings.timerSeconds
        wireCamera()
        wireSensors()
        isActive = true
        refreshScreenAwakeState()
        startCurrentMode()
    }

    func resume() {
        guard isAttached else { return }
        guard !isActive else { return }
        isActive = true
        pendingPauseAfterRecording = false
        refreshScreenAwakeState()
        let settings = currentSettings
        flashMode = settings.flashSetting
        timerSeconds = settings.timerSeconds
        startCurrentMode()
    }

    func pause() {
        isActive = false
        refreshScreenAwakeState()
        cancelCountdown()
        focusTask?.cancel()
        focusIndicator = nil
        showExposureSlider = false
        if isRecording {
            pendingPauseAfterRecording = true
            stopRecording()
            return
        }
        if isFinalizing || isCapturing {
            pendingPauseAfterRecording = true
            return
        }
        stopCurrentInputs()
    }

    /// Called by the camera screen whenever persistent settings change (GPS / orientation / sensors / flash / timer).
    func settingsDidChange(_ newSettings: AppSettings) {
        flashMode = newSettings.flashSetting
        timerSeconds = newSettings.timerSeconds
        camera.setVideoConfiguration(resolution: newSettings.videoResolution, frameRate: newSettings.videoFrameRate)
        camera.setDepthRecordingEnabled(newSettings.recordLiDARDepth)
        applySensors()
        camera.setTorch(enabled: videoEnabled && flashMode == .on)
    }

    private func wireCamera() {
        camera.onStateChanged = { [weak self] in
            Task { @MainActor [weak self] in self?.syncCameraState() }
        }
        camera.onVideoStarted = { [weak self] in
            Task { @MainActor [weak self] in self?.videoDidStart() }
        }
        camera.onVideoFinished = { [weak self] result in
            Task { @MainActor [weak self] in await self?.finishVideo(result) }
        }
    }

    private func wireSensors() {
        locationTracker.onLocation = { [weak self] sample in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.sampleStore.ingest(location: sample)
                self.telemetryRecorder?.append(location: sample)
                self.refreshLive()
            }
        }
        locationTracker.onHeading = { [weak self] sample in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.sampleStore.ingest(heading: sample)
                self.telemetryRecorder?.append(heading: sample)
                self.refreshLive()
            }
        }
        motionTracker.onSample = { [weak self] sample in
            DispatchQueue.main.async {
                Task { @MainActor [weak self] in
                    self?.handleMotionSample(sample)
                }
            }
        }
        estimatedVelocityTracker.onSample = { [weak self] sample in
            DispatchQueue.main.async {
                Task { @MainActor [weak self] in
                    self?.handleEstimatedVelocitySample(sample)
                }
            }
        }
        estimatedVelocityTracker.onStatus = { [weak self] status in
            DispatchQueue.main.async {
                Task { @MainActor [weak self] in
                    guard let self, self.estimatedVelocityTrackerRunning || status == .off else { return }
                    // Do not retain a numeric estimate once tracking is waiting/stale/unavailable.
                    if status != .tracking { self.estimatedVelocity = nil }
                    self.estimatedVelocityStatus = status
                }
            }
        }
    }

    func interfaceOrientationDidChange(_ orientation: UIInterfaceOrientation) {
        camera.setVideoRotationAngle(orientation.captureRotationAngle)
    }

    // MARK: Starting / stopping inputs

    private func startCurrentMode() {
        let settings = currentSettings
        cameraAuthStatus = camera.authorizationStatus
        cameraUnavailable = false
        cameraReady = false
        camera.start()
        applySensors()
        camera.setVideoConfiguration(resolution: settings.videoResolution, frameRate: settings.videoFrameRate)
        camera.setVideoRotationAngle(app?.orientationController.interfaceOrientation.captureRotationAngle ?? 90)
        camera.setVideoMode(videoEnabled)
        camera.setDepthRecordingEnabled(settings.recordLiDARDepth)
        camera.setTorch(enabled: videoEnabled && flashMode == .on)
    }

    private func stopCurrentInputs() {
        if camera.isConfigured || camera.isRunning {
            camera.stop()
        }
        locationTracker.stop()
        if motionTrackerRunning {
            motionTracker.stop()
            motionTrackerRunning = false
        }
        if estimatedVelocityTrackerRunning {
            estimatedVelocityTracker.stop()
            estimatedVelocityTrackerRunning = false
        }
        estimatedVelocity = nil
        estimatedVelocityStatus = .off
        cameraReady = false
        lidarDepthAvailable = false
    }

    private func applySensors() {
        let settings = currentSettings
        locationTracker.update(location: settings.recordLocation, heading: settings.recordOrientation)
        let wantsMotion = settings.recordSensors || settings.recordOrientation
        // In Video mode sample motion at the camera's active frame rate so telemetry and frames
        // share a cadence. Photo mode keeps the user's explicit sensor sample-rate preference.
        let motionRate = videoEnabled ? Double(camera.videoFrameRate) : settings.sensorSampleRateHz
        if wantsMotion {
            if !motionTrackerRunning || abs(motionTracker.currentRateHz - motionRate) > 0.01 {
                motionTracker.start(rateHz: motionRate)
                motionTrackerRunning = true
            }
        } else if motionTrackerRunning {
            motionTracker.stop()
            motionTrackerRunning = false
        }

        // The independent speed estimate uses Core Motion's pedometer, not the 20 Hz motion
        // buffer or GPS. It is opt-in and stays off if the device rejects the pedometer.
        if settings.estimateSpeedWithoutGPS {
            if !estimatedVelocityTrackerRunning {
                estimatedVelocityTrackerRunning = true
                estimatedVelocityStatus = .waiting
                estimatedVelocityTracker.start()
            }
        } else if estimatedVelocityTrackerRunning {
            estimatedVelocityTracker.stop()
            estimatedVelocityTrackerRunning = false
            estimatedVelocity = nil
            estimatedVelocityStatus = .off
        }
    }

    private func syncCameraState() {
        cameraAuthStatus = camera.authorizationStatus
        cameraReady = camera.isConfigured && camera.isRunning
        cameraUnavailable = camera.isUnavailable
        cameraPosition = camera.position
        cameraLens = camera.lens
        lidarDepthAvailable = camera.depthRecordingAvailable
        zoomChips = chipsForCurrentCamera()
        let display = displayMultiplier(lens: camera.lens, deviceZoom: Double(camera.zoomFactor))
        zoomReadout = display
        selectedLensChip = matchingChip(for: display)
        applySensors()
    }

    // MARK: Live sensor snapshots (real hardware)

    private func handleMotionSample(_ sample: SensorSample) {
        sampleStore.ingest(sensor: sample)
        telemetryRecorder?.append(sensor: sample)
        let heading = sampleStore.latestHeading
        let posture = PostureClassifier.posture(from: sample)
        let orientation = OrientationSample(
            timestamp: sample.timestamp,
            rollDegrees: sample.attitudeRollDegrees,
            pitchDegrees: sample.attitudePitchDegrees,
            yawDegrees: sample.attitudeYawDegrees,
            trueHeadingDegrees: heading?.trueHeading,
            magneticHeadingDegrees: heading?.magneticHeading,
            headingAccuracyDegrees: heading?.accuracy,
            posture: posture
        )
        sampleStore.ingest(orientation: orientation)
        telemetryRecorder?.append(orientation: orientation)
        refreshLive()
    }

    private func handleEstimatedVelocitySample(_ sample: EstimatedVelocitySample) {
        sampleStore.ingest(estimatedVelocity: sample)
        telemetryRecorder?.append(estimatedVelocity: sample)
        estimatedVelocity = sample
        estimatedVelocityStatus = .tracking
    }

    private func refreshLive() {
        var orientation = sampleStore.latestOrientation
        if orientation == nil, let motion = sampleStore.latestSensor {
            orientation = OrientationSample(
                timestamp: motion.timestamp,
                rollDegrees: motion.attitudeRollDegrees,
                pitchDegrees: motion.attitudePitchDegrees,
                yawDegrees: motion.attitudeYawDegrees,
                trueHeadingDegrees: sampleStore.latestHeading?.trueHeading,
                magneticHeadingDegrees: sampleStore.latestHeading?.magneticHeading,
                headingAccuracyDegrees: sampleStore.latestHeading?.accuracy,
                posture: PostureClassifier.posture(from: motion)
            )
        }
        let latest = sampleStore.latestSensor
        live = SensorSnapshot(
            location: sampleStore.latestLocation,
            heading: sampleStore.latestHeading,
            orientation: orientation,
            motion: latest,
            pressureHectopascals: latest?.pressureHectopascals,
            relativeAltitudeMeters: latest?.relativeAltitudeMeters
        )
    }

    // MARK: Flash / timer / mode / zoom

    func cycleFlash() {
        guard !isRecording, !isStartingRecording else { return }
        let next = flashMode.next
        flashMode = next
        app?.settingsStore.settings.flashSetting = next
        camera.setTorch(enabled: videoEnabled && next == .on)
        haptic(.light)
    }

    func cycleTimer() {
        cancelCountdown()
        let options = [0, 3, 10]
        let currentIndex = options.firstIndex(of: timerSeconds) ?? 0
        let next = options[(currentIndex + 1) % options.count]
        timerSeconds = next
        app?.settingsStore.settings.timerSeconds = next
        haptic(.light)
    }

    func toggleExposureSlider() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
            showExposureSlider.toggle()
        }
    }

    func setExposureBias(_ value: Double) {
        let clamped = max(-2.0, min(2.0, value))
        exposureBias = clamped
        camera.setExposureBias(Float(clamped))
    }

    func setVideoEnabled(_ enabled: Bool) {
        guard enabled != videoEnabled else { return }
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        videoEnabled = enabled
        haptic(.medium)
        camera.setVideoMode(enabled)
        applySensors()
        camera.setTorch(enabled: enabled && flashMode == .on)
    }

    private var telephotoDisplayZoom: Double? {
        guard camera.position == .back,
              camera.availableLenses.contains(.telephoto),
              let magnification = camera.lensMagnifications[.telephoto] else { return nil }
        return Double(magnification)
    }

    /// Upper display-zoom limit for the lens currently active on the camera.
    private var maximumDisplayZoom: Double {
        let magnification = Double(camera.lensMagnifications[cameraLens] ?? 1.0)
        return max(magnification, magnification * Double(camera.maxZoomFactor))
    }

    func chipsForCurrentCamera() -> [Double] {
        guard camera.position == .back else { return [1.0, 2.0, 3.0] }
        let lenses = camera.availableLenses
        var chips: [Double] = []
        if lenses.contains(.ultraWide) { chips.append(0.5) }
        chips.append(1.0)
        if let telephoto = telephotoDisplayZoom {
            let roundedTelephoto = (telephoto * 10).rounded() / 10
            if roundedTelephoto > 1.04 {
                chips.append(roundedTelephoto)
            }
            if roundedTelephoto < 4.96 {
                chips.append(5.0)
            }
            if cameraLens == .telephoto {
                let maximum = (maximumDisplayZoom * 10).rounded() / 10
                if maximum > (chips.last ?? 0) + 0.4 { chips.append(maximum) }
            }
        } else {
            chips.append(2.0)
            chips.append(3.0)
        }
        return chips
    }

    private func displayMultiplier(lens: CameraLens, deviceZoom: Double) -> Double {
        Double(camera.lensMagnifications[lens] ?? 1.0) * deviceZoom
    }

    private func matchingChip(for displayZoom: Double) -> Double? {
        zoomChips.first { abs($0 - displayZoom) < 0.04 }
    }

    func selectZoomChip(_ chip: Double) {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        cancelPendingLensSwitch()
        haptic(.light)
        if chip < 0.99 {
            guard camera.availableLenses.contains(.ultraWide) else { return }
            zoomReadout = 0.5
            selectedLensChip = 0.5
            if cameraLens == .ultraWide {
                camera.setZoomFactor(1.0)
            } else {
                camera.selectLens(.ultraWide, zoom: 1.0)
            }
        } else if let telephoto = telephotoDisplayZoom, telephoto > 1.04, chip >= telephoto - 0.04 {
            let deviceZoom = max(1.0, CGFloat(chip / telephoto))
            zoomReadout = chip
            selectedLensChip = matchingChip(for: chip)
            if cameraLens == .telephoto {
                camera.setZoomFactor(deviceZoom)
            } else {
                camera.selectLens(.telephoto, zoom: deviceZoom)
            }
        } else if chip <= 1.04 {
            zoomReadout = 1.0
            selectedLensChip = matchingChip(for: 1.0)
            if cameraLens == .wide {
                camera.setZoomFactor(1.0)
            } else {
                camera.selectLens(.wide, zoom: 1.0)
            }
        } else {
            let target = chip
            zoomReadout = target
            selectedLensChip = matchingChip(for: target)
            if cameraLens == .wide {
                camera.setZoomFactor(CGFloat(target))
            } else {
                camera.selectLens(.wide, zoom: CGFloat(target))
            }
        }
    }

    private var minimumDisplayZoom: Double {
        Double(camera.lensMagnifications[cameraLens] ?? 1.0)
    }

    /// Lens order for a continuous pinch across the current lens's optical/zoom bounds.
    private func neighboringLens(inDirection direction: Int) -> CameraLens? {
        let ordered = camera.availableLenses.sorted {
            (camera.lensMagnifications[$0] ?? 1.0) < (camera.lensMagnifications[$1] ?? 1.0)
        }
        guard let index = ordered.firstIndex(of: cameraLens) else { return nil }
        let next = index + (direction > 0 ? 1 : -1)
        guard ordered.indices.contains(next) else { return nil }
        return ordered[next]
    }

    private func cancelPendingLensSwitch() {
        pendingLensSwitchTask?.cancel()
        pendingLensSwitchTask = nil
        pendingLensSwitchDirection = 0
        pendingLensSwitchTarget = nil
    }

    /// Call when the pinch gesture ends so an abandoned boundary hold can never switch lenses.
    func endPinch() { cancelPendingLensSwitch() }

    private func scheduleLensSwitch(direction: Int, rawTarget: Double) {
        pendingLensSwitchTarget = rawTarget
        if pendingLensSwitchTask != nil, pendingLensSwitchDirection == direction { return }
        pendingLensSwitchTask?.cancel()
        pendingLensSwitchDirection = direction
        pendingLensSwitchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, let self else { return }
            self.completePendingLensSwitch()
        }
    }

    private func completePendingLensSwitch() {
        pendingLensSwitchTask = nil
        let direction = pendingLensSwitchDirection
        let rawTarget = pendingLensSwitchTarget ?? zoomReadout
        pendingLensSwitchDirection = 0
        pendingLensSwitchTarget = nil
        guard let next = neighboringLens(inDirection: direction) else { return }
        let magnification = Double(camera.lensMagnifications[next] ?? 1.0)
        zoomReadout = rawTarget
        selectedLensChip = matchingChip(for: rawTarget)
        camera.selectLens(next, zoom: CGFloat(rawTarget / max(0.1, magnification)))
        haptic(.light)
    }

    func applyPinch(scale: Double, baseDisplayZoom: Double) {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else {
            cancelPendingLensSwitch()
            return
        }
        let rawTarget = baseDisplayZoom * scale
        let minimum = minimumDisplayZoom
        let maximum = maximumDisplayZoom
        if rawTarget > maximum + 0.02, neighboringLens(inDirection: 1) != nil {
            scheduleLensSwitch(direction: 1, rawTarget: rawTarget)
        } else if rawTarget < minimum - 0.02, neighboringLens(inDirection: -1) != nil {
            scheduleLensSwitch(direction: -1, rawTarget: rawTarget)
        } else {
            cancelPendingLensSwitch()
        }
        let magnification = Double(camera.lensMagnifications[cameraLens] ?? 1.0)
        let target = max(minimum, min(rawTarget, maximum))
        zoomReadout = target
        selectedLensChip = matchingChip(for: target)
        camera.setZoomFactor(CGFloat(target / max(0.1, magnification)))
    }

    func flipCamera() {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        cancelPendingLensSwitch()
        cancelCountdown()
        haptic(.light)
        exposureBias = 0
        zoomReadout = 1.0
        selectedLensChip = 1.0
        camera.switchCamera { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.camera.setExposureBias(0)
            }
        }
    }

    func handlePreviewTap(layerPoint: CGPoint, devicePoint: CGPoint) {
        guard !isRecording, !isStartingRecording, !isFinalizing, countdown == nil else { return }
        camera.focusAndExpose(at: devicePoint)
        let indicator = FocusIndicator(id: UUID(), point: layerPoint, locked: false)
        focusIndicator = indicator
        focusTask?.cancel()
        focusTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled else { return }
            if self?.focusIndicator?.id == indicator.id {
                withAnimation(.easeOut(duration: 0.2)) {
                    self?.focusIndicator = nil
                }
            }
        }
        haptic(.light)
    }

    // MARK: Shutter

    func shutterTapped() {
        guard !isCapturingSnapshot else { return }
        if activeCountdownTask != nil {
            cancelCountdown()
            return
        }
        guard !isFinalizing, !isStartingRecording else { return }
        if isRecording {
            stopRecording()
            return
        }
        guard !isCapturing else { return }

        guard cameraAuthStatus == .authorized else {
            if cameraAuthStatus == .denied || cameraAuthStatus == .restricted {
                alertMessage = "Camera access is disabled for FieldCam. Enable it in Settings."
            }
            return
        }
        guard cameraReady else {
            alertMessage = "The camera is still starting. Try again in a moment."
            return
        }

        let seconds = timerSeconds
        if seconds > 0 {
            activeCountdownTask = Task { @MainActor [weak self] in
                guard let self = self else { return }
                for remaining in stride(from: seconds, through: 1, by: -1) {
                    if Task.isCancelled {
                        self.countdown = nil
                        return
                    }
                    self.countdown = remaining
                    self.haptic(.rigid)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                if Task.isCancelled {
                    self.countdown = nil
                    return
                }
                self.countdown = nil
                self.activeCountdownTask = nil
                self.beginCaptureNow()
            }
        } else {
            beginCaptureNow()
        }
    }

    private func cancelCountdown() {
        activeCountdownTask?.cancel()
        activeCountdownTask = nil
        countdown = nil
    }

    private func beginCaptureNow() {
        guard !isRecording, !isCapturing, !isFinalizing, !isStartingRecording else { return }
        if videoEnabled {
            startRecording()
        } else {
            capturePhotoNow()
        }
    }

    // MARK: Photo capture

    private func capturePhotoNow() {
        let shutterDate = Date()
        let nightMode = currentSettings.nightModeEnabled
        isCapturing = true
        refreshScreenAwakeState()
        haptic(.medium)
        let info = currentCameraInfo(flash: flashMode)
        pendingPhotoShutterDate = shutterDate
        pendingPhotoCameraInfo = info
        pendingPhotoNightMode = nightMode
        camera.capturePhoto(flash: flashMode, nightMode: nightMode) { [weak self] result in
            Task { @MainActor [weak self] in
                await self?.finishPhoto(result)
            }
        }
    }

    /// Captures a normal still into the library without stopping the active movie recording.
    /// The same shutter/photo pipeline is used, but recording state and orientation stay locked.
    func captureSnapshotDuringRecording() {
        guard isRecording, !isStartingRecording, !isFinalizing, !isCapturing, !isCapturingSnapshot else { return }
        guard cameraAuthStatus == .authorized else {
            alertMessage = "Camera access is disabled for FieldCam. Enable it in Settings."
            return
        }
        guard cameraReady else { return }
        let shutterDate = Date()
        isCapturingSnapshot = true
        haptic(.medium)
        pendingPhotoShutterDate = shutterDate
        pendingPhotoCameraInfo = currentCameraInfo(flash: flashMode)
        pendingPhotoNightMode = false
        camera.capturePhoto(flash: flashMode, nightMode: false) { [weak self] result in
            Task { @MainActor [weak self] in
                await self?.finishPhoto(result, isSnapshot: true)
            }
        }
    }

    private func finishPhoto(_ result: Result<PhotoCaptureOutput, Error>, isSnapshot: Bool = false) async {
        let shutter = pendingPhotoShutterDate ?? Date()
        let cameraInfo = pendingPhotoCameraInfo
        let nightMode = pendingPhotoNightMode
        pendingPhotoShutterDate = nil
        pendingPhotoCameraInfo = nil
        pendingPhotoNightMode = false
        switch result {
        case .failure(let error):
            if isSnapshot { isCapturingSnapshot = false } else { isCapturing = false }
            refreshScreenAwakeState()
            alertMessage = error.localizedDescription
            if !isSnapshot { handleDeferredPauseIfNeeded() }
        case .success(let output):
            let settings = currentSettings
            let options = settings.captureOptions(videoEnabled: false)
            var window = CaptureWindow.photo(
                shutter: shutter,
                preRollSeconds: options.preRollSeconds,
                postRollSeconds: options.postRollSeconds,
                captureCompletedAt: output.capturedAt
            )
            let remaining = window.end.timeIntervalSinceNow
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            var clip = sampleStore.clip(from: window.start, to: window.end)
            if options.recordLocation && clip.locations.isEmpty && locationTracker.isAuthorized {
                // CoreLocation's first fix can take a moment after a fresh permission grant or indoors.
                // Do not stamp a just-taken photo "no GPS fix" while a fix is already on its way: wait
                // up to two seconds and extend the window to include whatever arrives during the wait.
                let deadline = Date().addingTimeInterval(2.0)
                while clip.locations.isEmpty && Date() < deadline && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    window.end = max(window.end, Date())
                    clip = sampleStore.clip(from: window.start, to: window.end)
                }
            }
            let photoLocation = SampleLookup.nearest(clip.locations, to: shutter, timestamp: \.timestamp)
            let rawImage = UIImage(data: output.data)
            var info = cameraInfo ?? currentCameraInfo(flash: flashMode)
            if let rawImage {
                let pixelWidth = Int(rawImage.size.width * rawImage.scale)
                let pixelHeight = Int(rawImage.size.height * rawImage.scale)
                info.resolution = "\(pixelWidth)x\(pixelHeight)"
            }
            let comment = Self.photoMetadataComment(info: info, nightMode: nightMode, imageData: output.data)
            let photoData = Self.embeddedPhotoMetadataJPEG(output.data, location: photoLocation, comment: comment) ?? output.data
            let image = UIImage(data: photoData) ?? rawImage
            let thumbnail = image.flatMap { Self.thumbnailJPEG(from: $0, maxDimension: 480) }
            let draft = CaptureDraft(
                title: nil,
                createdAt: shutter,
                kind: .photo,
                source: CaptureOrigin.source,
                options: options,
                window: window,
                mediaFileName: "photo.jpg",
                mediaContentType: "image/jpeg",
                mediaData: photoData,
                mediaPixelWidth: image.map { Int($0.size.width * $0.scale) },
                mediaPixelHeight: image.map { Int($0.size.height * $0.scale) },
                thumbnailJPEG: thumbnail,
                camera: info,
                device: DeviceInfoProvider.current(),
                simulation: CaptureOrigin.simulationInfo,
                notes: nil,
                samples: clip
            )
            await persistDraft(draft, locationExpected: options.recordLocation, isVideo: false, isSnapshot: isSnapshot)
        }
    }

    // MARK: Video capture

    private func startRecording() {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing else { return }
        let settings = currentSettings
        let options = settings.captureOptions(videoEnabled: true)
        activeRecordingOptions = options
        DiagnosticJournal.shared.record("recording", "requested video depth=\(options.recordLiDARDepth) location=\(options.recordLocation) sensors=\(options.recordSensors)")
        haptic(.medium)
        activeRecordingCameraInfo = currentCameraInfo(flash: flashMode)
        isStartingRecording = true
        refreshScreenAwakeState()
        camera.startVideoRecording { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let error = error {
                    self.isStartingRecording = false
                    self.activeRecordingOptions = nil
                    self.activeRecordingCameraInfo = nil
                    self.refreshScreenAwakeState()
                    self.alertMessage = error.localizedDescription
                }
            }
        }
    }

    private func beginRecordingClock() {
        let start = Date()
        activeRecordingStart = start
        isRecording = true
        app?.orientationController.lock()
        recordingElapsed = 0
        refreshScreenAwakeState()
        startRecordingTimer()
        startTelemetryRecorder(start: start)
    }

    private func startTelemetryRecorder(start: Date) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldCam-telemetry-\(UUID().uuidString)", isDirectory: true)
        do {
            let recorder = try CaptureTelemetryRecorder(directoryURL: directory, id: UUID())
            let preRoll = max(0, activeRecordingOptions?.preRollSeconds ?? 0)
            let seed = sampleStore.clip(from: start.addingTimeInterval(-preRoll), to: Date())
            recorder.append(seed)
            telemetryRecorder = recorder
        } catch {
            alertMessage = "Could not start telemetry logging: \(error.localizedDescription)"
            if isRecording { stopRecording() }
        }
    }

    private func discardTelemetryRecorder() {
        guard let recorder = telemetryRecorder else { return }
        telemetryRecorder = nil
        _ = try? recorder.finish()
        try? FileManager.default.removeItem(at: recorder.log.directoryURL)
    }

    private func videoDidStart() {
        isStartingRecording = false
        guard !isRecording else { return }
        beginRecordingClock()
    }

    private func startRecordingTimer() {
        recordingTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recordingTick() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        recordingTimer = timer
        storageTickCounter = 0
        recordingTick()
    }

    private func recordingTick() {
        guard isRecording, let start = activeRecordingStart else { return }
        recordingElapsed = max(0, Date().timeIntervalSince(start))
        storageTickCounter += 1
        if storageTickCounter % 10 == 0 {
            checkRecordingStorage()
        }
    }

    /// Stops before the volume is full so there is room to finish the video and build the ZIP.
    private func checkRecordingStorage() {
        let recordingURL = FileManager.default.temporaryDirectory
        let libraryURL = app?.library.library.rootURL ?? recordingURL
        // The movie is written in temp and then staged/archived in the library. Require room on
        // both volumes; normally they are the same app-container volume.
        let capacities = [recordingURL, libraryURL].compactMap { DeviceStorage.availableBytes(at: $0) }
        guard let freeBytes = capacities.min() else { return }
        let videoBytes = camera.recordingFileSizeBytes
        // Depth is streamed uncompressed and can dwarf the movie; it must be counted both as
        // live input and as a second copy in the final ZIP. The same is true for long telemetry.
        let depthBytes = camera.recordingDepthFileSizeBytes
        var telemetryBytes: Int64 = 0
        if let log = telemetryRecorder?.log {
            for file in log.allFileURLs {
                let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
                let bytes = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                telemetryBytes = CaptureStorageBudget.adding(telemetryBytes, bytes)
            }
        }
        let required = CaptureStorageBudget.requiredFreeBytesIncludingStagingCopy(
            videoBytes: videoBytes, depthBytes: depthBytes, telemetryBytes: telemetryBytes
        )
        guard freeBytes < required else { return }
        DiagnosticJournal.shared.record("storage", "low space stop videoBytes=\(videoBytes) depthBytes=\(depthBytes) telemetryBytes=\(telemetryBytes) freeBytes=\(freeBytes) requiredBytes=\(required)", level: .warning)
        alertMessage = "Recording stopped because the device is low on storage. Saving the clip now."
        stopRecording()
    }

    private func stopRecording() {
        guard isRecording, !isFinalizing else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        isFinalizing = true
        refreshScreenAwakeState()
        haptic(.light)
        camera.stopVideoRecording()
    }

    private func finishVideo(_ result: Result<VideoCaptureOutput, Error>) async {
        guard isFinalizing || isRecording else {
            // A recording that finished unexpectedly still needs finalizing.
            return
        }
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        guard let start = activeRecordingStart else {
            isFinalizing = false
            finishRecordingCleanup()
            refreshScreenAwakeState()
            handleDeferredPauseIfNeeded()
            return
        }
        switch result {
        case .failure(let error):
            DiagnosticJournal.shared.record("recording", "finished with failure: \(error.localizedDescription)", level: .error)
            isFinalizing = false
            alertMessage = error.localizedDescription
            finishRecordingCleanup()
            refreshScreenAwakeState()
            handleDeferredPauseIfNeeded()
        case .success(let output):
            let options = activeRecordingOptions ?? currentSettings.captureOptions(videoEnabled: true)
            let endDate = Date()
            let windowStart = start.addingTimeInterval(-options.preRollSeconds)
            let windowEnd = endDate.addingTimeInterval(options.postRollSeconds)
            let wait = windowEnd.timeIntervalSinceNow
            if wait > 0 {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            let depthRecording = output.depthRecording
            let depthDirectory = depthRecording?.frameFileURL.deletingLastPathComponent()
            let recorder = telemetryRecorder
            let telemetryDirectory = recorder?.log.directoryURL
            var telemetryLog: CaptureTelemetryLog?
            if let recorder {
                telemetryRecorder = nil
                telemetryLog = try? recorder.finish()
            }
            defer {
                try? FileManager.default.removeItem(at: output.fileURL)
                if let telemetryDirectory { try? FileManager.default.removeItem(at: telemetryDirectory) }
                if let depthDirectory { try? FileManager.default.removeItem(at: depthDirectory) }
            }
            // Fallback for a telemetry-log failure: the live buffer still holds the recent window.
            let clip = sampleStore.clip(from: windowStart, to: windowEnd)
            var info = activeRecordingCameraInfo ?? currentCameraInfo(
                flash: flashMode,
                hasAudio: output.hasAudio,
                resolution: "\(output.pixelWidth)x\(output.pixelHeight)"
            )
            info.hasAudio = output.hasAudio
            info.resolution = "\(output.pixelWidth)x\(output.pixelHeight)"
            let draft = CaptureDraft(
                title: nil,
                createdAt: start,
                kind: .video,
                source: CaptureOrigin.source,
                options: options,
                window: CaptureWindow(start: windowStart, shutter: start, end: windowEnd),
                mediaFileName: output.fileName,
                mediaContentType: output.contentType,
                mediaData: Data(),
                mediaFileURL: output.fileURL,
                telemetryLog: telemetryLog,
                mediaDurationSeconds: output.duration,
                mediaPixelWidth: output.pixelWidth,
                mediaPixelHeight: output.pixelHeight,
                thumbnailJPEG: output.thumbnailJPEG,
                camera: info,
                device: DeviceInfoProvider.current(),
                simulation: CaptureOrigin.simulationInfo,
                notes: nil,
                samples: clip,
                depthRecording: depthRecording
            )
            DiagnosticJournal.shared.record("packaging", "start depthFrames=\(depthRecording?.frames.count ?? 0) payloadBytes=\(CaptureStorageBudget.payloadBytes(for: draft)) telemetryBytes=\(CaptureStorageBudget.telemetryBytes(for: draft)) requiredFreeBytes=\(CaptureStorageBudget.requiredFreeBytes(for: draft))")
            await persistDraft(draft, locationExpected: options.recordLocation, isVideo: true)
        }
    }

    // MARK: Persisting drafts

    private func persistDraft(_ draft: CaptureDraft, locationExpected: Bool, isVideo: Bool, isSnapshot: Bool = false) async {
        if !isSnapshot { isFinalizing = true }
        defer {
            if isSnapshot {
                isCapturingSnapshot = false
            } else {
                isCapturing = false
                isFinalizing = false
                if isVideo { finishRecordingCleanup() }
                refreshScreenAwakeState()
                handleDeferredPauseIfNeeded()
            }
        }
        do {
            guard let library = app?.library else {
                DiagnosticJournal.shared.record("library", "save unavailable: capture library missing", level: .error)
                alertMessage = "The capture library is not available."
                return
            }
            let record = try await library.save(draft: draft)
            DiagnosticJournal.shared.record("library", "save succeeded zipBytes=\(record.zipByteSize) durationSeconds=\(String(format: "%.2f", record.durationSeconds))")
            if currentSettings.hapticsEnabled {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            var message = isVideo ? "Video saved as ZIP" : "Photo saved as ZIP"
            message += " · \(AppFormat.bytes(record.zipByteSize))"
            if locationExpected && !record.hasLocation {
                message += " · no GPS fix"
            }
            app?.showToast(message, style: .success, icon: isVideo ? "video.fill" : "camera.fill")
        } catch {
            DiagnosticJournal.shared.record("library", "save failed: \(error.localizedDescription)", level: .error)
            alertMessage = error.localizedDescription
        }
    }

    private func finishRecordingCleanup() {
        app?.orientationController.unlock()
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        isStartingRecording = false
        activeRecordingStart = nil
        activeRecordingOptions = nil
        activeRecordingCameraInfo = nil
        recordingElapsed = 0
        storageTickCounter = 0
        discardTelemetryRecorder()
    }

    private func handleDeferredPauseIfNeeded() {
        if pendingPauseAfterRecording && !isActive && !isRecording && !isFinalizing && !isCapturing {
            pendingPauseAfterRecording = false
            stopCurrentInputs()
        }
    }

    private func currentCameraInfo(flash: FlashSetting, hasAudio: Bool? = nil, resolution: String? = nil) -> CameraInfo {
        CameraInfo(
            position: camera.position.rawValue,
            lens: camera.lens.rawValue,
            zoomFactor: zoomReadout,
            flashMode: flash.rawValue,
            hasAudio: hasAudio,
            resolution: resolution
        )
    }

    /// Adds the chosen GPS fix and a compact FieldCam camera-info comment to the JPEG EXIF
    /// without changing image pixels. If ImageIO cannot rewrite the metadata, the original JPEG
    /// is used unchanged.
    private static func embeddedPhotoMetadataJPEG(_ data: Data, location: LocationSample?, comment: String) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        var metadata = properties
        if let location {
            var gps = (properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]) ?? [:]
            gps[kCGImagePropertyGPSLatitude as String] = abs(location.latitude)
            gps[kCGImagePropertyGPSLatitudeRef as String] = location.latitude >= 0 ? "N" : "S"
            gps[kCGImagePropertyGPSLongitude as String] = abs(location.longitude)
            gps[kCGImagePropertyGPSLongitudeRef as String] = location.longitude >= 0 ? "E" : "W"
            gps[kCGImagePropertyGPSAltitude as String] = abs(location.altitude)
            gps[kCGImagePropertyGPSAltitudeRef as String] = location.altitude < 0 ? 1 : 0
            if location.horizontalAccuracy >= 0 {
                gps[kCGImagePropertyGPSHPositioningError as String] = location.horizontalAccuracy
            }
            if location.speed >= 0 {
                gps[kCGImagePropertyGPSSpeed as String] = location.speed
                gps[kCGImagePropertyGPSSpeedRef as String] = "K"
            }
            if location.course >= 0 {
                gps[kCGImagePropertyGPSImgDirection as String] = location.course
                gps[kCGImagePropertyGPSImgDirectionRef as String] = "T"
            }
            let utc = TimeZone(secondsFromGMT: 0)!
            let parts = Calendar(identifier: .gregorian).dateComponents(in: utc, from: location.timestamp)
            if let year = parts.year, let month = parts.month, let day = parts.day,
               let hour = parts.hour, let minute = parts.minute, let second = parts.second {
                gps[kCGImagePropertyGPSDateStamp as String] = String(format: "%04d:%02d:%02d", year, month, day)
                gps[kCGImagePropertyGPSTimeStamp as String] = String(format: "%02d:%02d:%02d", hour, minute, second)
            }
            metadata[kCGImagePropertyGPSDictionary as String] = gps
        }
        var exif = (metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]) ?? [:]
        exif[kCGImagePropertyExifUserComment as String] = comment
        metadata[kCGImagePropertyExifDictionary as String] = exif
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(destination, source, 0, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    /// Plain-ASCII text stored in EXIF UserComment so other viewers can show which FieldCam
    /// camera mode produced the image. Photo-only lens settings come from the captured JPEG's EXIF.
    private static func photoMetadataComment(info: CameraInfo, nightMode: Bool, imageData: Data) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let zoom = String(format: "%.2fx", info.zoomFactor)
        let resolution = info.resolution ?? "unknown"
        var parts = [
            "FieldCam \(version)", "photo", "camera=\(info.position)/\(info.lens)",
            "zoom=\(zoom)", "flash=\(info.flashMode)", "resolution=\(resolution)",
            "nightMode=\(nightMode ? "on" : "off")"
        ]
        if let source = CGImageSourceCreateWithData(imageData as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
           let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if let fNumber = exif[kCGImagePropertyExifFNumber as String] as? NSNumber {
                parts.append(String(format: "aperture=f/%.1f", fNumber.doubleValue))
            }
            if let focalLength = exif[kCGImagePropertyExifFocalLength as String] as? NSNumber {
                parts.append(String(format: "focalLength=%.1fmm", focalLength.doubleValue))
            }
            if let exposure = exif[kCGImagePropertyExifExposureTime as String] as? NSNumber {
                let seconds = exposure.doubleValue
                if seconds > 0, seconds < 1 {
                    parts.append(String(format: "shutter=1/%.0fs", 1.0 / seconds))
                } else if seconds > 0 {
                    parts.append(String(format: "shutter=%.2fs", seconds))
                }
            }
            if let isoValues = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber],
               let iso = isoValues.first {
                parts.append("ISO=\(iso.intValue)")
            }
        }
        return parts.joined(separator: " | ")
    }

    private static func thumbnailJPEG(from image: UIImage, maxDimension: CGFloat) -> Data? {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(sourceSize.width, sourceSize.height))
        let target = CGSize(width: max(1, (sourceSize.width * scale).rounded()), height: max(1, (sourceSize.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let thumbnail = renderer.image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return thumbnail.jpegData(compressionQuality: 0.8)
    }

    // MARK: Haptics

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard currentSettings.hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
