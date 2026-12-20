import Foundation
import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import Combine

struct FocusIndicator: Equatable {
    let id: UUID
    let point: CGPoint
    let locked: Bool
}

@MainActor
final class CameraViewModel: ObservableObject {
    static let simulationMaximumDuration: TimeInterval = 30
    static let realMaximumDuration = CameraController.maximumVideoDuration

    let camera = CameraController()
    private let locationTracker = LocationTracker()
    private let motionTracker = MotionTracker()
    private let sampleStore = CaptureSampleStore(retentionSeconds: 180)

    private var app: AppEnvironment?
    private var isAttached = false
    private var isActive = false
    private var motionTrackerRunning = false

    // MARK: Published UI state

    /// Photo (false) is the default camera mode. It is never persisted, so every launch starts in Photo mode.
    @Published var videoEnabled = false
    @Published var live = SensorSnapshot()
    @Published var cameraAuthStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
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
    @Published var countdown: Int?
    @Published var alertMessage: String?
    @Published var focusIndicator: FocusIndicator?
    @Published var zoomReadout: Double = 1.0
    @Published var selectedLensChip: Double? = 1.0
    @Published var zoomChips: [Double] = [1.0, 2.0, 3.0]
    @Published var cameraPosition: CameraPosition = .back
    @Published var cameraLens: CameraLens = .wide
    @Published var isSimulationActive = false
    @Published var maxRecordingDuration: TimeInterval = CameraController.maximumVideoDuration

    // MARK: Private runtime state

    private var simulationTimer: Timer?
    private var simulationStartDate = Date()
    private var simulationConfig = SimulationConfig()
    private var simulationSimulator = SensorSimulator()

    private var activeCountdownTask: Task<Void, Never>?
    private var focusTask: Task<Void, Never>?
    private var recordingTimer: Timer?
    private var activeRecordingStart: Date?
    private var activeRecordingOptions: CaptureOptions?
    private var activeRecordingCameraInfo: CameraInfo?
    private(set) var isStartingRecording = false
    private var pendingPauseAfterRecording = false

    private var pendingPhotoShutterDate: Date?
    private var pendingPhotoCameraInfo: CameraInfo?

    private var currentSettings: AppSettings {
        app?.settingsStore.settings ?? AppSettings()
    }

    var activeSimulationConfig: SimulationConfig { simulationConfig }

    func simulatedSceneElapsed(at date: Date) -> TimeInterval {
        max(0, date.timeIntervalSince(simulationStartDate))
    }

    var areControlsLocked: Bool {
        isRecording || isStartingRecording || isFinalizing || isCapturing || countdown != nil
    }

    var isBusySaving: Bool {
        isFinalizing && !isRecording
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
        startCurrentMode()
    }

    func resume() {
        guard isAttached else { return }
        guard !isActive else { return }
        isActive = true
        pendingPauseAfterRecording = false
        let settings = currentSettings
        flashMode = settings.flashSetting
        timerSeconds = settings.timerSeconds
        startCurrentMode()
    }

    func pause() {
        isActive = false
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

        if newSettings.simulationEnabled != isSimulationActive {
            guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing else {
                // Defer switching until the active capture completes.
                pendingPauseAfterRecording = true
                return
            }
            stopCurrentInputs()
            startCurrentMode()
            return
        }

        if newSettings.simulationEnabled {
            if newSettings.simulationConfig != simulationConfig, !isRecording, !isFinalizing, !isCapturing {
                startSimulationDriver(config: newSettings.simulationConfig)
            }
        } else {
            applyRealSensors()
            camera.setTorch(enabled: videoEnabled && flashMode == .on)
        }
    }

    private func wireCamera() {
        camera.onStateChanged = { [weak self] in
            Task { @MainActor [weak self] in self?.syncCameraState() }
        }
        camera.onVideoStarted = { [weak self] in
            Task { @MainActor [weak self] in self?.realVideoDidStart() }
        }
        camera.onVideoFinished = { [weak self] result in
            Task { @MainActor [weak self] in await self?.finishRealVideo(result) }
        }
    }

    private func wireSensors() {
        locationTracker.onLocation = { [weak self] sample in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.sampleStore.ingest(location: sample)
                self.refreshLive()
            }
        }
        locationTracker.onHeading = { [weak self] sample in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.sampleStore.ingest(heading: sample)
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
    }

    // MARK: Starting / stopping inputs

    private func startCurrentMode() {
        let settings = currentSettings
        isSimulationActive = settings.simulationEnabled
        if settings.simulationEnabled {
            stopRealInputs()
            cameraUnavailable = false
            cameraReady = false
            maxRecordingDuration = min(Self.simulationMaximumDuration, Self.realMaximumDuration)
            cameraPosition = cameraPosition == .front && cameraPosition != .back ? cameraPosition : .back
            applySimulatedLensDefaultsIfNeeded()
            startSimulationDriver(config: settings.simulationConfig)
        } else {
            stopSimulationDriver()
            cameraAuthStatus = AVCaptureDevice.authorizationStatus(for: .video)
            cameraUnavailable = false
            maxRecordingDuration = Self.realMaximumDuration
            camera.start()
            applyRealSensors()
            camera.setVideoMode(videoEnabled)
            camera.setTorch(enabled: videoEnabled && flashMode == .on)
        }
    }

    private func stopCurrentInputs() {
        stopSimulationDriver()
        stopRealInputs()
        locationTracker.stop()
        if motionTrackerRunning {
            motionTracker.stop()
            motionTrackerRunning = false
        }
        cameraReady = false
    }

    private func stopSimulationDriver() {
        simulationTimer?.invalidate()
        simulationTimer = nil
    }

    private func stopRealInputs() {
        if camera.isConfigured || camera.isRunning {
            camera.stop()
        }
        cameraReady = false
    }

    private func applyRealSensors() {
        guard !isSimulationActive else { return }
        let settings = currentSettings
        locationTracker.update(location: settings.recordLocation, heading: settings.recordOrientation)
        let wantsMotion = settings.recordSensors || settings.recordOrientation
        if wantsMotion {
            if !motionTrackerRunning || abs(motionTracker.currentRateHz - settings.sensorSampleRateHz) > 0.01 {
                motionTracker.start(rateHz: settings.sensorSampleRateHz)
                motionTrackerRunning = true
            }
        } else if motionTrackerRunning {
            motionTracker.stop()
            motionTrackerRunning = false
        }
    }

    private func syncCameraState() {
        cameraAuthStatus = camera.authorizationStatus
        cameraReady = camera.isConfigured && camera.isRunning
        if isSimulationActive { return }
        cameraUnavailable = camera.isUnavailable
        cameraPosition = camera.position
        cameraLens = camera.lens
        zoomChips = chipsForCurrentCamera()
        let display = displayMultiplier(lens: camera.lens, deviceZoom: Double(camera.zoomFactor))
        zoomReadout = display
        selectedLensChip = matchingChip(for: display)
    }

    // MARK: Simulation driver

    private func startSimulationDriver(config: SimulationConfig) {
        stopSimulationDriver()
        simulationConfig = config
        simulationSimulator = SensorSimulator(config: config)
        simulationStartDate = Date()
        sampleStore.clear()
        live = SensorSnapshot()
        let rate = simulationSimulator.config.sampleRateHz
        let timer = Timer(timeInterval: 1.0 / rate, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tickSimulation() }
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        simulationTimer = timer
        tickSimulation()
    }

    private func tickSimulation() {
        let elapsed = max(0, Date().timeIntervalSince(simulationStartDate))
        let reading = simulationSimulator.reading(atElapsed: elapsed, startDate: simulationStartDate)
        sampleStore.ingest(reading.snapshot)
        live = reading.snapshot
    }

    private func simulatedElapsed() -> TimeInterval {
        max(0, Date().timeIntervalSince(simulationStartDate))
    }

    // MARK: Live sensor snapshots (real hardware)

    private func handleMotionSample(_ sample: SensorSample) {
        sampleStore.ingest(sensor: sample)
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
        refreshLive()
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
        if !isSimulationActive {
            camera.setTorch(enabled: videoEnabled && next == .on)
        }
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
        if !isSimulationActive {
            camera.setExposureBias(Float(clamped))
        }
    }

    func setVideoEnabled(_ enabled: Bool) {
        guard enabled != videoEnabled else { return }
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        videoEnabled = enabled
        haptic(.medium)
        if !isSimulationActive {
            camera.setVideoMode(enabled)
            camera.setTorch(enabled: enabled && flashMode == .on)
        }
    }

    func chipsForCurrentCamera() -> [Double] {
        if isSimulationActive {
            return cameraPosition == .back ? [0.5, 1.0, 2.0, 3.0] : [1.0, 2.0, 3.0]
        }
        if camera.availableLenses.contains(.ultraWide) {
            return [0.5, 1.0, 2.0, 3.0]
        }
        return [1.0, 2.0, 3.0]
    }

    private func applySimulatedLensDefaultsIfNeeded() {
        zoomChips = chipsForCurrentCamera()
        if cameraPosition == .front {
            cameraLens = .wide
            if zoomReadout < 1.0 { zoomReadout = 1.0 }
        }
        selectedLensChip = matchingChip(for: zoomReadout)
    }

    private func displayMultiplier(lens: CameraLens, deviceZoom: Double) -> Double {
        lens == .ultraWide ? 0.5 * deviceZoom : deviceZoom
    }

    private func matchingChip(for displayZoom: Double) -> Double? {
        zoomChips.first { abs($0 - displayZoom) < 0.04 }
    }

    func selectZoomChip(_ chip: Double) {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        haptic(.light)
        if isSimulationActive {
            if chip < 0.99 && cameraPosition == .back {
                cameraLens = .ultraWide
                zoomReadout = 0.5
                selectedLensChip = 0.5
            } else {
                cameraLens = .wide
                zoomReadout = chip
                selectedLensChip = matchingChip(for: chip)
            }
            return
        }
        if chip < 0.99 {
            guard camera.availableLenses.contains(.ultraWide) else { return }
            zoomReadout = 0.5
            selectedLensChip = 0.5
            camera.selectLens(.ultraWide, zoom: 1.0)
        } else if cameraLens == .wide {
            zoomReadout = chip
            selectedLensChip = matchingChip(for: chip)
            camera.setZoomFactor(CGFloat(chip))
        } else {
            zoomReadout = chip
            selectedLensChip = matchingChip(for: chip)
            camera.selectLens(.wide, zoom: CGFloat(chip))
        }
    }

    func applyPinch(scale: Double, baseDisplayZoom: Double) {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        let rawTarget = baseDisplayZoom * scale
        if isSimulationActive {
            let minimum = cameraPosition == .back ? 0.5 : 1.0
            let target = max(minimum, min(rawTarget, 5.0))
            if cameraPosition == .back {
                cameraLens = target < 0.99 ? .ultraWide : .wide
            } else {
                cameraLens = .wide
            }
            zoomReadout = target
            selectedLensChip = matchingChip(for: target)
            return
        }
        if cameraLens == .ultraWide {
            let target = max(0.5, min(rawTarget, 1.0))
            let deviceZoom = target / 0.5
            zoomReadout = target
            selectedLensChip = matchingChip(for: target)
            camera.setZoomFactor(CGFloat(deviceZoom))
        } else {
            let target = max(1.0, min(rawTarget, 5.0))
            zoomReadout = target
            selectedLensChip = matchingChip(for: target)
            camera.setZoomFactor(CGFloat(target))
        }
    }

    func flipCamera() {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing, countdown == nil else { return }
        cancelCountdown()
        haptic(.light)
        exposureBias = 0
        if isSimulationActive {
            cameraPosition = cameraPosition == .back ? .front : .back
            cameraLens = .wide
            zoomReadout = 1.0
            zoomChips = chipsForCurrentCamera()
            selectedLensChip = 1.0
        } else {
            zoomReadout = 1.0
            selectedLensChip = 1.0
            camera.switchCamera { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.camera.setExposureBias(0)
                }
            }
        }
    }

    func handlePreviewTap(layerPoint: CGPoint, devicePoint: CGPoint) {
        guard !isRecording, !isStartingRecording, !isFinalizing, countdown == nil else { return }
        if !isSimulationActive {
            camera.focusAndExpose(at: devicePoint)
        }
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

        if !isSimulationActive {
            guard cameraAuthStatus == .authorized else {
                if cameraAuthStatus == .denied || cameraAuthStatus == .restricted {
                    alertMessage = "Camera access is disabled for FieldCam. Enable it in Settings, or turn on Simulator Mode."
                }
                return
            }
            guard cameraReady else {
                alertMessage = "The camera is still starting. Try again in a moment, or turn on Simulator Mode in Settings."
                return
            }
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
        isCapturing = true
        haptic(.medium)
        if isSimulationActive {
            Task { @MainActor [weak self] in
                await self?.captureSimulatedPhoto(shutterDate: shutterDate)
            }
        } else {
            let info = currentRealCameraInfo(flash: flashMode)
            pendingPhotoShutterDate = shutterDate
            pendingPhotoCameraInfo = info
            camera.capturePhoto(flash: flashMode) { [weak self] result in
                Task { @MainActor [weak self] in
                    await self?.finishRealPhoto(result)
                }
            }
        }
    }

    private func captureSimulatedPhoto(shutterDate: Date) async {
        let settings = currentSettings
        let options = settings.captureOptions(videoEnabled: false)
        let config = simulationSimulator.config
        let elapsed = simulatedElapsed()
        let position = cameraPosition
        let zoom = zoomReadout
        let bias = exposureBias
        let photoData = SimulatedSceneRenderer.photoJPEG(
            elapsed: elapsed, zoom: zoom, position: position, timestamp: shutterDate, exposureBias: bias,
            latitude: config.baseLatitude, longitude: config.baseLongitude
        ) ?? Data()
        let thumbData = SimulatedSceneRenderer.thumbnailJPEG(
            elapsed: elapsed, zoom: zoom, position: position, timestamp: shutterDate,
            latitude: config.baseLatitude, longitude: config.baseLongitude
        )
        let windowStart = shutterDate.addingTimeInterval(-options.preRollSeconds)
        let windowEnd = shutterDate.addingTimeInterval(options.postRollSeconds)
        let wait = windowEnd.timeIntervalSinceNow + 0.12
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        let clip = sampleStore.clip(from: windowStart, to: windowEnd)
        let cameraInfo = CameraInfo(
            position: position.rawValue, lens: cameraLens.rawValue, zoomFactor: zoom, flashMode: flashMode.rawValue,
            hasAudio: false, resolution: "1200x1600"
        )
        let draft = CaptureDraft(
            title: nil,
            createdAt: shutterDate,
            kind: .photo,
            source: .simulated,
            options: options,
            window: CaptureWindow(start: windowStart, shutter: shutterDate, end: windowEnd),
            mediaFileName: "photo.jpg",
            mediaContentType: "image/jpeg",
            mediaData: photoData,
            mediaPixelWidth: 1200,
            mediaPixelHeight: 1600,
            thumbnailJPEG: thumbData,
            camera: cameraInfo,
            device: .simulatedLab,
            simulation: simulationSimulator.simulationInfo,
            notes: nil,
            samples: clip
        )
        await persistDraft(draft, locationExpected: options.recordLocation, isVideo: false)
    }

    private func finishRealPhoto(_ result: Result<PhotoCaptureOutput, Error>) async {
        let shutter = pendingPhotoShutterDate ?? Date()
        let cameraInfo = pendingPhotoCameraInfo
        pendingPhotoShutterDate = nil
        pendingPhotoCameraInfo = nil
        switch result {
        case .failure(let error):
            isCapturing = false
            alertMessage = error.localizedDescription
            handleDeferredPauseIfNeeded()
        case .success(let output):
            let settings = currentSettings
            let options = settings.captureOptions(videoEnabled: false)
            let windowStart = shutter.addingTimeInterval(-options.preRollSeconds)
            let windowEnd = shutter.addingTimeInterval(options.postRollSeconds)
            let remaining = windowEnd.timeIntervalSinceNow
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            let clip = sampleStore.clip(from: windowStart, to: windowEnd)
            let image = UIImage(data: output.data)
            let thumbnail = image.flatMap { Self.thumbnailJPEG(from: $0, maxDimension: 480) }
            var info = cameraInfo ?? currentRealCameraInfo(flash: flashMode)
            if let image = image {
                let pixelWidth = Int(image.size.width * image.scale)
                let pixelHeight = Int(image.size.height * image.scale)
                info.resolution = "\(pixelWidth)x\(pixelHeight)"
            }
            let draft = CaptureDraft(
                title: nil,
                createdAt: shutter,
                kind: .photo,
                source: .device,
                options: options,
                window: CaptureWindow(start: windowStart, shutter: shutter, end: windowEnd),
                mediaFileName: "photo.jpg",
                mediaContentType: "image/jpeg",
                mediaData: output.data,
                mediaPixelWidth: image.map { Int($0.size.width * $0.scale) },
                mediaPixelHeight: image.map { Int($0.size.height * $0.scale) },
                thumbnailJPEG: thumbnail,
                camera: info,
                device: DeviceInfoProvider.current(),
                simulation: nil,
                notes: nil,
                samples: clip
            )
            await persistDraft(draft, locationExpected: options.recordLocation, isVideo: false)
        }
    }

    // MARK: Video capture

    private func startRecording() {
        guard !isRecording, !isStartingRecording, !isFinalizing, !isCapturing else { return }
        let settings = currentSettings
        let options = settings.captureOptions(videoEnabled: true)
        activeRecordingOptions = options
        maxRecordingDuration = isSimulationActive ? min(Self.simulationMaximumDuration, Self.realMaximumDuration) : Self.realMaximumDuration
        haptic(.medium)
        if isSimulationActive {
            activeRecordingCameraInfo = CameraInfo(
                position: cameraPosition.rawValue, lens: cameraLens.rawValue, zoomFactor: zoomReadout,
                flashMode: flashMode.rawValue, hasAudio: false, resolution: "540x960"
            )
            beginRecordingClock()
        } else {
            activeRecordingCameraInfo = currentRealCameraInfo(
                flash: flashMode,
                hasAudio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                resolution: "1920x1080"
            )
            isStartingRecording = true
            camera.startVideoRecording { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if let error = error {
                        self.isStartingRecording = false
                        self.activeRecordingOptions = nil
                        self.activeRecordingCameraInfo = nil
                        self.alertMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func beginRecordingClock() {
        let start = Date()
        activeRecordingStart = start
        isRecording = true
        recordingElapsed = 0
        startRecordingTimer()
    }

    private func realVideoDidStart() {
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
        recordingTick()
    }

    private func recordingTick() {
        guard isRecording, let start = activeRecordingStart else { return }
        recordingElapsed = max(0, Date().timeIntervalSince(start))
        if isSimulationActive, recordingElapsed >= maxRecordingDuration {
            stopRecording()
        }
    }

    private func stopRecording() {
        guard isRecording, !isFinalizing else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        isFinalizing = true
        haptic(.light)
        if isSimulationActive {
            Task { @MainActor [weak self] in
                await self?.finalizeSimulatedVideo()
            }
        } else {
            camera.stopVideoRecording()
        }
    }

    private func finalizeSimulatedVideo() async {
        guard let start = activeRecordingStart else {
            isFinalizing = false
            return
        }
        let options = activeRecordingOptions ?? currentSettings.captureOptions(videoEnabled: true)
        let rawDuration = max(0.2, Date().timeIntervalSince(start))
        let limit = min(Self.simulationMaximumDuration, Self.realMaximumDuration)
        let duration = min(rawDuration, limit)
        let windowStart = start.addingTimeInterval(-options.preRollSeconds)
        let windowEnd = start.addingTimeInterval(duration).addingTimeInterval(options.postRollSeconds)
        let wait = windowEnd.timeIntervalSinceNow + 0.1
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        let clip = sampleStore.clip(from: windowStart, to: windowEnd)
        let config = simulationSimulator.config
        let startElapsed = max(0, start.timeIntervalSince(simulationStartDate))
        let position = cameraPosition
        let zoom = zoomReadout
        let bias = exposureBias
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("FieldCam-SimVideo-\(UUID().uuidString).mp4")
        do {
            let data = try await SimulatedSceneRenderer.renderVideo(
                to: tempURL,
                duration: duration,
                startDate: start,
                startElapsed: startElapsed,
                zoom: zoom,
                position: position,
                exposureBias: bias,
                latitude: config.baseLatitude,
                longitude: config.baseLongitude
            )
            let thumb = SimulatedSceneRenderer.thumbnailJPEG(
                elapsed: startElapsed + 0.2, zoom: zoom, position: position, timestamp: start.addingTimeInterval(0.2),
                latitude: config.baseLatitude, longitude: config.baseLongitude
            )
            try? FileManager.default.removeItem(at: tempURL)
            var info = activeRecordingCameraInfo ?? CameraInfo(position: position.rawValue, lens: cameraLens.rawValue, zoomFactor: zoom, flashMode: flashMode.rawValue)
            info.resolution = "540x960"
            let draft = CaptureDraft(
                title: nil,
                createdAt: start,
                kind: .video,
                source: .simulated,
                options: options,
                window: CaptureWindow(start: windowStart, shutter: start, end: windowEnd),
                mediaFileName: "video.mp4",
                mediaContentType: "video/mp4",
                mediaData: data,
                mediaDurationSeconds: duration,
                mediaPixelWidth: 540,
                mediaPixelHeight: 960,
                thumbnailJPEG: thumb,
                camera: info,
                device: .simulatedLab,
                simulation: simulationSimulator.simulationInfo,
                notes: nil,
                samples: clip
            )
            await persistDraft(draft, locationExpected: options.recordLocation, isVideo: true)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            isFinalizing = false
            alertMessage = error.localizedDescription
            finishRecordingCleanup()
            handleDeferredPauseIfNeeded()
        }
    }

    private func finishRealVideo(_ result: Result<VideoCaptureOutput, Error>) async {
        guard isFinalizing || isRecording else {
            // A recording that finished unexpectedly (e.g. max duration reached) still needs finalizing.
            return
        }
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        guard let start = activeRecordingStart else {
            isFinalizing = false
            finishRecordingCleanup()
            handleDeferredPauseIfNeeded()
            return
        }
        switch result {
        case .failure(let error):
            isFinalizing = false
            alertMessage = error.localizedDescription
            finishRecordingCleanup()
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
            let clip = sampleStore.clip(from: windowStart, to: windowEnd)
            var info = activeRecordingCameraInfo ?? currentRealCameraInfo(flash: flashMode, hasAudio: output.hasAudio, resolution: "1920x1080")
            info.hasAudio = output.hasAudio
            let draft = CaptureDraft(
                title: nil,
                createdAt: start,
                kind: .video,
                source: .device,
                options: options,
                window: CaptureWindow(start: windowStart, shutter: start, end: windowEnd),
                mediaFileName: "video.mov",
                mediaContentType: "video/quicktime",
                mediaData: output.data,
                mediaDurationSeconds: output.duration,
                mediaPixelWidth: 1080,
                mediaPixelHeight: 1920,
                thumbnailJPEG: output.thumbnailJPEG,
                camera: info,
                device: DeviceInfoProvider.current(),
                simulation: nil,
                notes: nil,
                samples: clip
            )
            await persistDraft(draft, locationExpected: options.recordLocation, isVideo: true)
        }
    }

    // MARK: Persisting drafts

    private func persistDraft(_ draft: CaptureDraft, locationExpected: Bool, isVideo: Bool) async {
        isFinalizing = true
        defer {
            isCapturing = false
            isFinalizing = false
            if isVideo { finishRecordingCleanup() }
            handleDeferredPauseIfNeeded()
        }
        do {
            guard let library = app?.library else {
                alertMessage = "The capture library is not available."
                return
            }
            let record = try await library.save(draft: draft)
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
            alertMessage = error.localizedDescription
        }
    }

    private func finishRecordingCleanup() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        isStartingRecording = false
        activeRecordingStart = nil
        activeRecordingOptions = nil
        activeRecordingCameraInfo = nil
        recordingElapsed = 0
    }

    private func handleDeferredPauseIfNeeded() {
        if pendingPauseAfterRecording && !isActive && !isRecording && !isFinalizing && !isCapturing {
            pendingPauseAfterRecording = false
            stopCurrentInputs()
        }
    }

    private func currentRealCameraInfo(flash: FlashSetting, hasAudio: Bool? = nil, resolution: String? = nil) -> CameraInfo {
        CameraInfo(
            position: camera.position.rawValue,
            lens: camera.lens.rawValue,
            zoomFactor: zoomReadout,
            flashMode: flash.rawValue,
            hasAudio: hasAudio,
            resolution: resolution
        )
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
