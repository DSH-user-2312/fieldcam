import Foundation
import AVFoundation
import UIKit
import Combine
import SwiftUI
import CoreImage

private extension VideoResolution {
    var sessionPresets: [AVCaptureSession.Preset] {
        switch self {
        case .hd720: return [.hd1280x720]
        case .hd1080: return [.hd1920x1080]
        case .uhd4K: return [.hd4K3840x2160, .hd1920x1080]
        }
    }
}

/// AVFoundation camera pipeline: photo capture, 1080p movie recording with optional audio,
/// lens switching, zoom, focus/exposure, flash and torch.
final class CameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()

    /// Production preview surface backed by AVCaptureVideoPreviewLayer.
    func makePreviewView(onTap: @escaping (CGPoint, CGPoint) -> Void) -> AnyView {
        AnyView(CameraPreviewView(session: session, onTap: onTap))
    }

    private let sessionQueue = DispatchQueue(label: "com.fieldcam.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let videoDataQueue = DispatchQueue(label: "com.fieldcam.camera.video-data")
    private let depthDataOutput = AVCaptureDepthDataOutput()
    private let depthDataQueue = DispatchQueue(label: "com.fieldcam.camera.depth")
    private let luminanceContext = CIContext(options: nil)
    private var lastLuminanceTime = Date.distantPast

    // Session-queue-owned state.
    private var configured = false
    private var desiredPosition: CameraPosition = .back
    private var desiredLens: CameraLens = .wide
    private var desiredZoom: CGFloat = 1.0
    private var desiredVideoMode = false
    private var desiredVideoResolution: VideoResolution = .hd1080
    private var desiredVideoFrameRate: VideoFrameRate = .fps30
    private var desiredVideoRotationAngle: CGFloat = 90
    private var desiredDepthRecording = false
    private var depthOutputConfigured = false
    // Owned by depthDataQueue.
    private var depthRecordingArmed = false
    private var depthRecordingActive = false
    private var depthWriter: DepthFrameWriter?
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var activeDevice: AVCaptureDevice?
    private var pendingPhotoCompletion: ((Result<PhotoCaptureOutput, Error>) -> Void)?
    private var pendingPhotoUsesLongExposure = false
    private var recordingOutputURL: URL?
    private var recordingStartDate: Date?
    private var recordingHasAudio = false

    /// Approximate bytes written by the active recording (used to stop before the volume fills).
    var recordingFileSizeBytes: Int64 {
        guard let url = recordingOutputURL else { return 0 }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Bytes written by the active LiDAR depth stream. The depth callback queue owns the writer.
    var recordingDepthFileSizeBytes: Int64 {
        depthDataQueue.sync { Int64(depthWriter?.bytesWritten ?? 0) }
    }

    // UI-facing state (main thread).
    @Published private(set) var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var isRunning = false
    @Published private(set) var isConfigured = false
    @Published private(set) var isUnavailable = false
    @Published private(set) var position: CameraPosition = .back
    @Published private(set) var lens: CameraLens = .wide
    @Published private(set) var availableLenses: [CameraLens] = [.wide]
    @Published private(set) var lensMagnifications: [CameraLens: CGFloat] = [.wide: 1.0]
    @Published private(set) var zoomFactor: CGFloat = 1.0
    @Published private(set) var maxZoomFactor: CGFloat = 5.0
    @Published private(set) var isRecording = false
    @Published private(set) var isCapturingPhoto = false
    @Published private(set) var isTorchOn = false
    @Published private(set) var videoMode = false
    @Published private(set) var videoFrameRate = 30
    /// True when the active back-wide video configuration is actually delivering depth.
    @Published private(set) var depthRecordingAvailable = false
    /// Average camera-scene luminance (0…1), sampled from the live video stream.
    @Published private(set) var luminance: Double?

    var onPhotoCaptured: ((Result<PhotoCaptureOutput, Error>) -> Void)?
    var onVideoStarted: (() -> Void)?
    var onVideoFinished: ((Result<VideoCaptureOutput, Error>) -> Void)?
    var onAuthorizationChanged: ((AVAuthorizationStatus) -> Void)?
    var onStateChanged: (() -> Void)?
    var onError: ((String) -> Void)?

    // MARK: Device lookup helpers

    private static func device(for position: CameraPosition, lens: CameraLens) -> AVCaptureDevice? {
        if position == .front {
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        switch lens {
        case .ultraWide:
            if let ultraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
                return ultraWide
            }
        case .telephoto:
            if let telephoto = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) {
                return telephoto
            }
        case .wide:
            break
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private static func bestFormat(for device: AVCaptureDevice, resolution: VideoResolution, frameRate: VideoFrameRate, requireDepth: Bool = false) -> AVCaptureDevice.Format? {
        let wantedFPS = Double(frameRate.rawValue)
        let sameResolution = device.formats.filter { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let width = Int(dims.width)
            let height = Int(dims.height)
            return (width == resolution.pixelHeight && height == resolution.pixelWidth)
                || (width == resolution.pixelWidth && height == resolution.pixelHeight)
        }
        return sameResolution.first { format in
            (!requireDepth || !format.supportedDepthDataFormats.isEmpty)
                && format.videoSupportedFrameRateRanges.contains {
                wantedFPS >= $0.minFrameRate && wantedFPS <= $0.maxFrameRate
            }
        }
    }

    private static func lidarDepthDevice() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back)
    }

    private static func lensOptions(for position: CameraPosition) -> [CameraLens] {
        guard position == .back else { return [.wide] }
        var lenses: [CameraLens] = []
        if AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil {
            lenses.append(.ultraWide)
        }
        if AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil {
            lenses.append(.wide)
        }
        if AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) != nil {
            lenses.append(.telephoto)
        }
        return lenses.isEmpty ? [.wide] : lenses
    }

    /// Optical magnification of the telephoto lens relative to the 1x wide camera.
    /// Virtual multi-camera devices publish the zoom factors where each physical lens takes over:
    /// triple-camera factors are relative to the 0.5x ultra-wide (e.g. [2, 5] => 2.5x telephoto).
    private static func telephotoMagnification(position: CameraPosition) -> CGFloat {
        guard position == .back else { return 1.0 }
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            let factors = triple.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
            if factors.count >= 2, factors[0] > 0 {
                return max(1.0, factors[factors.count - 1] / factors[0])
            }
        }
        if let dual = AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back),
           let last = dual.virtualDeviceSwitchOverVideoZoomFactors.last {
            return max(1.0, CGFloat(last.doubleValue))
        }
        return 2.0
    }

    private static func displayMagnification(for lens: CameraLens, position: CameraPosition) -> CGFloat {
        guard position == .back else { return 1.0 }
        switch lens {
        case .ultraWide: return 0.5
        case .wide: return 1.0
        case .telephoto: return telephotoMagnification(position: position)
        }
    }

    private static func lensMagnifications(for position: CameraPosition) -> [CameraLens: CGFloat] {
        var values: [CameraLens: CGFloat] = [:]
        for lens in lensOptions(for: position) {
            values[lens] = displayMagnification(for: lens, position: position)
        }
        if values.isEmpty { values[.wide] = 1.0 }
        return values
    }

    /// Returns a *device* zoom factor. The back wide/tele caps are 5× of the selected lens's
    /// own field of view (matching the Camera app's ~5× digital crop): a 2.5× telephoto therefore
    /// reaches a 12.5× display zoom. The previous code divided a 5× display cap by the lens
    /// magnification, artificially stopping that telephoto at 5× display (2× device).
    private static func maxZoom(for lens: CameraLens, position: CameraPosition, device: AVCaptureDevice?) -> CGFloat {
        let requestedDeviceZoom: CGFloat
        if position == .front {
            requestedDeviceZoom = 4.0
        } else if lens == .ultraWide {
            requestedDeviceZoom = 2.0
        } else {
            requestedDeviceZoom = 5.0
        }
        let deviceCap = CGFloat(device?.activeFormat.videoMaxZoomFactor ?? requestedDeviceZoom)
        return max(1.0, min(requestedDeviceZoom, deviceCap))
    }

    private func onMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    // MARK: Lifecycle

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        onMain {
            self.authorizationStatus = status
            self.onStateChanged?()
        }
        switch status {
        case .authorized:
            sessionQueue.async { [weak self] in self?.configureAndRunLocked() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                let updated = AVCaptureDevice.authorizationStatus(for: .video)
                DispatchQueue.main.async {
                    self?.authorizationStatus = updated
                    self?.onAuthorizationChanged?(updated)
                    self?.onStateChanged?()
                }
                if updated == .authorized {
                    self?.sessionQueue.async { self?.configureAndRunLocked() }
                }
            }
        default:
            onMain {
                self.isRunning = false
                self.onAuthorizationChanged?(status)
                self.onStateChanged?()
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.onMain {
                self.isRunning = false
                self.onStateChanged?()
            }
        }
    }

    private func configureAndRunLocked() {
        guard !configured else {
            if !session.isRunning { session.startRunning() }
            let running = session.isRunning
            onMain {
                self.isRunning = running
                self.onStateChanged?()
            }
            return
        }
        applyConfigurationLocked(startIfNeeded: true)
    }

    // MARK: Configuration (session queue only)

    private func applyConfigurationLocked(startIfNeeded: Bool) {
        if desiredPosition == .front || !Self.lensOptions(for: desiredPosition).contains(desiredLens) {
            desiredLens = .wide
        }
        let depthEligible = desiredDepthRecording && desiredVideoMode && desiredPosition == .back && desiredLens == .wide
        let depthDevice = depthEligible ? Self.lidarDepthDevice() : nil
        guard let device = depthDevice ?? Self.device(for: desiredPosition, lens: desiredLens) else {
            configured = false
            depthOutputConfigured = false
            onMain {
                self.isUnavailable = true
                self.isConfigured = false
                self.isRunning = false
                self.depthRecordingAvailable = false
                self.onError?("No camera is available on this device.")
                self.onStateChanged?()
            }
            return
        }

        session.beginConfiguration()
        for input in session.inputs {
            session.removeInput(input)
        }
        videoInput = nil
        audioInput = nil

        // A session preset selects a default format (often 30 fps). Pick an explicit device
        // format that advertises the requested resolution and frame rate instead; otherwise
        // choosing 60 fps silently stays at 30.
        var matchedVideoFormat = desiredVideoMode
            ? Self.bestFormat(for: device, resolution: desiredVideoResolution, frameRate: desiredVideoFrameRate, requireDepth: depthDevice != nil)
            : nil
        var depthFormat: AVCaptureDevice.Format?
        if depthDevice != nil {
            depthFormat = matchedVideoFormat?.supportedDepthDataFormats.first {
                $0.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_DepthFloat16
            } ?? matchedVideoFormat?.supportedDepthDataFormats.first
            if matchedVideoFormat == nil || depthFormat == nil {
                matchedVideoFormat = Self.bestFormat(for: device, resolution: desiredVideoResolution, frameRate: desiredVideoFrameRate)
                depthFormat = nil
            }
        }
        if matchedVideoFormat != nil {
            session.sessionPreset = .inputPriority
        } else {
            let presetCandidates: [AVCaptureSession.Preset] = desiredVideoMode
                ? (desiredVideoResolution.sessionPresets + [.high])
                : [.photo, .hd1920x1080, .high]
            if let preset = presetCandidates.first(where: { session.canSetSessionPreset($0) }) {
                session.sessionPreset = preset
            }
        }

        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }
        if !session.outputs.contains(videoDataOutput), session.canAddOutput(videoDataOutput) {
            videoDataOutput.alwaysDiscardsLateVideoFrames = true
            videoDataOutput.setSampleBufferDelegate(self, queue: videoDataQueue)
            session.addOutput(videoDataOutput)
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw CameraControllerError.configuration("The camera input could not be added to the capture session.")
            }
            session.addInput(input)
            videoInput = input
        } catch {
            session.commitConfiguration()
            onMain {
                self.isUnavailable = true
                self.onError?(error.localizedDescription)
                self.onStateChanged?()
            }
            return
        }

        if desiredVideoMode, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let microphone = AVCaptureDevice.default(for: .audio),
           let audio = try? AVCaptureDeviceInput(device: microphone),
           session.canAddInput(audio) {
            session.addInput(audio)
            audioInput = audio
        }
        if depthFormat != nil {
            if !session.outputs.contains(depthDataOutput), session.canAddOutput(depthDataOutput) {
                depthDataOutput.isFilteringEnabled = false
                depthDataOutput.setDelegate(self, callbackQueue: depthDataQueue)
                session.addOutput(depthDataOutput)
            }
        } else if session.outputs.contains(depthDataOutput) {
            session.removeOutput(depthDataOutput)
        }
        let depthConfigured = depthFormat != nil && session.outputs.contains(depthDataOutput)
        session.commitConfiguration()
        activeDevice = device

        var maxZoom = Self.maxZoom(for: desiredLens, position: desiredPosition, device: device)
        var clampedZoom = max(1.0, min(desiredZoom, maxZoom))
        do {
            try device.lockForConfiguration()
            if let matchedVideoFormat {
                device.activeFormat = matchedVideoFormat
                if depthConfigured, let depthFormat {
                    device.activeDepthDataFormat = depthFormat
                }
                maxZoom = Self.maxZoom(for: desiredLens, position: desiredPosition, device: device)
                clampedZoom = max(1.0, min(desiredZoom, maxZoom))
            }
            if desiredVideoMode {
                let targetFPS = Double(desiredVideoFrameRate.rawValue)
                let supportsTarget = device.activeFormat.videoSupportedFrameRateRanges.contains {
                    targetFPS >= $0.minFrameRate && targetFPS <= $0.maxFrameRate
                }
                if supportsTarget {
                    let duration = CMTime(value: 1, timescale: CMTimeScale(desiredVideoFrameRate.rawValue))
                    device.activeVideoMinFrameDuration = duration
                    device.activeVideoMaxFrameDuration = duration
                }
            }
            device.videoZoomFactor = min(clampedZoom, device.activeFormat.videoMaxZoomFactor)
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        } catch {
            // Zoom setup failure is non-fatal; capture still works at default zoom.
        }
        desiredZoom = clampedZoom
        depthOutputConfigured = depthConfigured
        let activeDuration = device.activeVideoMinFrameDuration
        let snapshotFrameRate = (desiredVideoMode && activeDuration.isValid && activeDuration.seconds > 0)
            ? Int((1.0 / activeDuration.seconds).rounded())
            : desiredVideoFrameRate.rawValue

        applyVideoRotationAngleLocked()

        configured = true
        if startIfNeeded {
            if !session.isRunning { session.startRunning() }
        } else if !session.isRunning {
            session.startRunning()
        }

        let running = session.isRunning
        let snapshotPosition = desiredPosition
        let snapshotLens = desiredLens
        let snapshotLenses = Self.lensOptions(for: snapshotPosition)
        let snapshotMaxZoom = maxZoom
        let snapshotZoom = clampedZoom
        let snapshotVideo = desiredVideoMode
        let snapshotMagnifications = Self.lensMagnifications(for: snapshotPosition)
        let snapshotFPS = snapshotFrameRate
        let snapshotDepth = depthConfigured
        onMain {
            self.isConfigured = true
            self.isUnavailable = false
            self.isRunning = running
            self.depthRecordingAvailable = snapshotDepth
            self.position = snapshotPosition
            self.lens = snapshotLens
            self.availableLenses = snapshotLenses
            self.lensMagnifications = snapshotMagnifications
            self.maxZoomFactor = snapshotMaxZoom
            self.zoomFactor = snapshotZoom
            self.videoMode = snapshotVideo
            self.videoFrameRate = snapshotFPS
            self.onStateChanged?()
        }
    }

    // MARK: Controls

    func setVideoMode(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.desiredVideoMode = enabled
            if !self.configured {
                return
            }
            let apply = { [weak self] in
                guard let self = self else { return }
                self.sessionQueue.async {
                    self.applyConfigurationLocked(startIfNeeded: false)
                }
            }
            if enabled && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                // Reconfigure immediately (video works without audio) and add the microphone if permission is granted.
                self.applyConfigurationLocked(startIfNeeded: false)
                AVCaptureDevice.requestAccess(for: .audio) { _ in apply() }
            } else {
                self.applyConfigurationLocked(startIfNeeded: false)
            }
        }
    }

    func setVideoRotationAngle(_ angle: CGFloat) {
        guard [0, 90, 180, 270].contains(angle) else { return }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.desiredVideoRotationAngle = angle
            self.applyVideoRotationAngleLocked()
        }
    }

    private func applyVideoRotationAngleLocked() {
        let angle = desiredVideoRotationAngle
        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        if let connection = movieOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        if let connection = depthDataOutput.connection(with: .depthData), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    func setDepthRecordingEnabled(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self, self.desiredDepthRecording != enabled else { return }
            self.desiredDepthRecording = enabled
            if self.configured {
                self.applyConfigurationLocked(startIfNeeded: false)
            }
        }
    }

    func setVideoConfiguration(resolution: VideoResolution, frameRate: VideoFrameRate) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let changed = self.desiredVideoResolution != resolution || self.desiredVideoFrameRate != frameRate
            self.desiredVideoResolution = resolution
            self.desiredVideoFrameRate = frameRate
            if changed, self.configured {
                self.applyConfigurationLocked(startIfNeeded: false)
            }
        }
    }

    func switchCamera(completion: ((CameraPosition) -> Void)? = nil) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let newPosition: CameraPosition = self.desiredPosition == .back ? .front : .back
            guard Self.device(for: newPosition, lens: .wide) != nil else {
                self.onMain { completion?(self.desiredPosition) }
                return
            }
            self.desiredPosition = newPosition
            self.desiredLens = .wide
            self.desiredZoom = 1.0
            if self.configured {
                self.applyConfigurationLocked(startIfNeeded: false)
            }
            let finalPosition = self.desiredPosition
            self.onMain { completion?(finalPosition) }
        }
    }

    func selectLens(_ lens: CameraLens, zoom: CGFloat, completion: (() -> Void)? = nil) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.configured else {
                self.onMain { completion?() }
                return
            }
            if Self.lensOptions(for: self.desiredPosition).contains(lens) {
                self.desiredLens = lens
            } else {
                self.desiredLens = .wide
            }
            self.desiredZoom = zoom
            self.applyConfigurationLocked(startIfNeeded: false)
            self.onMain { completion?() }
        }
    }

    func setZoomFactor(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self = self, self.configured, let device = self.activeDevice else { return }
            let maxZoom = Self.maxZoom(for: self.desiredLens, position: self.desiredPosition, device: device)
            let clamped = max(1.0, min(factor, maxZoom))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = min(clamped, device.activeFormat.videoMaxZoomFactor)
                device.unlockForConfiguration()
                self.desiredZoom = clamped
                let value = clamped
                self.onMain { self.zoomFactor = value }
            } catch {
                // Ignore transient zoom failures during rapid pinches.
            }
        }
    }

    func setExposureBias(_ bias: Float) {
        sessionQueue.async { [weak self] in
            guard let self = self, self.configured, let device = self.activeDevice else { return }
            do {
                try device.lockForConfiguration()
                let clamped = max(device.minExposureTargetBias, min(bias, device.maxExposureTargetBias))
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                // Non-fatal.
            }
        }
    }

    func focusAndExpose(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self = self, self.configured, let device = self.activeDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                // Non-fatal.
            }
        }
    }

    func setTorch(enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.activeDevice, device.hasTorch else { return }
            let target: AVCaptureDevice.TorchMode = (enabled && self.desiredVideoMode) ? .on : .off
            guard device.isTorchModeSupported(target) else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = target
                device.unlockForConfiguration()
                self.onMain { self.isTorchOn = target == .on }
            } catch {
                // Torch failure does not block recording.
            }
        }
    }

    private static func makeVideoThumbnail(url: URL, duration: TimeInterval) -> Data? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 640)
        let time = CMTime(seconds: min(0.3, max(0.0, duration / 2.0)), preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        let image = UIImage(cgImage: cgImage)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: image.size))
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.jpegData(compressionQuality: 0.8)
    }

    // MARK: Photo capture

    func capturePhoto(flash: FlashSetting, nightMode: Bool = false, completion: @escaping (Result<PhotoCaptureOutput, Error>) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.configured, self.session.isRunning, self.pendingPhotoCompletion == nil else {
                self.onMain { completion(.failure(CameraControllerError.notReady)) }
                return
            }
            let settings = AVCapturePhotoSettings()
            let requested: AVCaptureDevice.FlashMode
            switch flash {
            case .auto: requested = .auto
            case .on: requested = .on
            case .off: requested = .off
            }
            settings.flashMode = self.photoOutput.supportedFlashModes.contains(requested) ? requested : .off
            if self.photoOutput.maxPhotoQualityPrioritization.rawValue >= AVCapturePhotoOutput.QualityPrioritization.quality.rawValue {
                settings.photoQualityPrioritization = .quality
            }
            self.applyVideoRotationAngleLocked()
            self.pendingPhotoCompletion = completion
            self.pendingPhotoUsesLongExposure = false
            self.onMain { self.isCapturingPhoto = true }
            if nightMode {
                self.startLongExposurePhotoLocked(settings: settings)
            } else {
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    /// Photo-mode Night mode: trade ISO for a longer shutter while keeping the same auto-exposure
    /// brightness. Apple's Night mode instead captures and fuses multiple frames over its 1–3 s
    /// countdown; AVFoundation does not expose that computational pipeline, so this is an original
    /// single-exposure approximation, capped at 3 s and by the active format's maxExposureDuration.
    private func startLongExposurePhotoLocked(settings: AVCapturePhotoSettings) {
        var startedCustomExposure = false
        if let device = activeDevice {
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if let plan = Self.nightExposurePlan(
                    durationSeconds: device.exposureDuration.seconds,
                    iso: device.iso,
                    minISO: device.activeFormat.minISO,
                    maxDurationSeconds: device.activeFormat.maxExposureDuration.seconds
                ) {
                    pendingPhotoUsesLongExposure = true
                    device.setExposureModeCustom(duration: plan.duration, iso: plan.iso) { [weak self] _ in
                        self?.sessionQueue.async { [weak self] in
                            guard let self = self else { return }
                            self.photoOutput.capturePhoto(with: settings, delegate: self)
                        }
                    }
                    startedCustomExposure = true
                }
            } catch {
                pendingPhotoUsesLongExposure = false
            }
        }
        if !startedCustomExposure {
            pendingPhotoUsesLongExposure = false
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    /// Returns a longer, equivalent-brightness exposure when headroom exists. The shutter target
    /// matches the system Night mode's handheld 1–3 s capture window (capped by the active
    /// format's maxExposureDuration). The achieved gain is limited by lowering ISO no lower than
    /// the format's minISO, so highlights are not simply overexposed.
    static func nightExposurePlan(
        durationSeconds: Double, iso: Float, minISO: Float, maxDurationSeconds: Double
    ) -> (duration: CMTime, iso: Float)? {
        guard durationSeconds.isFinite, durationSeconds > 0, iso > 0, minISO > 0,
              maxDurationSeconds.isFinite, maxDurationSeconds > durationSeconds else { return nil }
        let longest = min(maxDurationSeconds, 3.0)
        let gain = min(longest / durationSeconds, Double(iso / minISO))
        guard gain > 1.2 else { return nil }
        return (CMTime(seconds: durationSeconds * gain, preferredTimescale: 1_000_000_000), max(minISO, iso / Float(gain)))
    }

    private func restoreAutoExposureLocked() {
        guard let device = activeDevice, device.isExposureModeSupported(.continuousAutoExposure) else { return }
        do {
            try device.lockForConfiguration()
            device.exposureMode = .continuousAutoExposure
            device.unlockForConfiguration()
        } catch {}
    }

    // MARK: Video recording

    func startVideoRecording(completion: @escaping (Error?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.configured, self.session.isRunning, self.desiredVideoMode else {
                self.onMain { completion(CameraControllerError.notReady) }
                return
            }
            guard !self.movieOutput.isRecording else {
                self.onMain { completion(nil) }
                return
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("FieldCam-Recording-\(UUID().uuidString).mov")
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
            self.recordingOutputURL = url
            self.recordingHasAudio = self.audioInput != nil
            self.applyVideoRotationAngleLocked()
            self.depthDataQueue.sync {
                self.depthWriter?.cancel()
                self.depthWriter = nil
                self.depthRecordingActive = false
                self.depthRecordingArmed = self.depthOutputConfigured
            }
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            self.onMain { completion(nil) }
        }
    }

    func stopVideoRecording() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
        }
    }
}


// MARK: - Live video analytics (luminance)

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // We only need a low-rate estimate for the live lighting readout; discard the rest cheaply.
        let now = Date()
        guard now.timeIntervalSince(lastLuminanceTime) >= 0.25 else { return }
        lastLuminanceTime = now
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let areaAverage = image.applyingFilter("CIAreaAverage", parameters: [
            kCIInputExtentKey: CIVector(cgRect: image.extent)
        ])
        var rgba = [UInt8](repeating: 0, count: 4)
        luminanceContext.render(
            areaAverage,
            toBitmap: &rgba,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        let value = (0.2126 * Double(rgba[0]) + 0.7152 * Double(rgba[1]) + 0.0722 * Double(rgba[2])) / 255.0
        DispatchQueue.main.async { [weak self] in
            self?.luminance = value
        }
        _ = output; _ = connection
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let result: Result<PhotoCaptureOutput, Error>
        if let error = error {
            result = .failure(error)
        } else if let data = photo.fileDataRepresentation(), !data.isEmpty {
            result = .success(PhotoCaptureOutput(data: data, capturedAt: Date()))
        } else {
            result = .failure(CameraControllerError.captureFailed("The camera returned no photo data."))
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let usedLongExposure = self.pendingPhotoUsesLongExposure
            self.pendingPhotoUsesLongExposure = false
            if usedLongExposure { self.restoreAutoExposureLocked() }
            let completion = self.pendingPhotoCompletion
            self.pendingPhotoCompletion = nil
            self.onMain {
                self.isCapturingPhoto = false
                completion?(result)
            }
        }
        _ = output
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

extension CameraController: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.recordingStartDate = Date()
            self.depthDataQueue.sync {
                self.depthRecordingActive = self.depthRecordingArmed
            }
        }
        onMain {
            self.isRecording = true
            self.onVideoStarted?()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let start = self.recordingStartDate
            let hasAudio = self.recordingHasAudio
            self.recordingStartDate = nil
            self.recordingOutputURL = nil
            let depthRecording: DepthRecordingInput? = self.depthDataQueue.sync {
                self.depthRecordingArmed = false
                self.depthRecordingActive = false
                guard let writer = self.depthWriter else { return nil }
                self.depthWriter = nil
                do {
                    let finished = try writer.finish()
                    DiagnosticJournal.shared.record("depth", "finished frames=\(finished.frames.count) bytes=\(finished.expectedByteLength)")
                    return finished
                } catch {
                    DiagnosticJournal.shared.record("depth", "finish failed: \(error.localizedDescription)", level: .error)
                    try? FileManager.default.removeItem(at: writer.directoryURL)
                    return nil
                }
            }

            var succeeded = error == nil
            if let nsError = error as NSError?, (nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true {
                succeeded = true
            }

            let result: Result<VideoCaptureOutput, Error>
            if succeeded {
                let attributes = try? FileManager.default.attributesOfItem(atPath: outputFileURL.path)
                let byteSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
                if byteSize > 0 {
                    let elapsed = start.map { Date().timeIntervalSince($0) } ?? 0
                    let asset = AVURLAsset(url: outputFileURL)
                    let assetDuration = asset.duration.seconds
                    let duration = (assetDuration.isFinite && assetDuration > 0) ? assetDuration : max(0.2, elapsed)
                    let videoTrack = asset.tracks(withMediaType: .video).first
                    let transformed = videoTrack.map { $0.naturalSize.applying($0.preferredTransform) }
                    let pixelWidth = Int(abs(transformed?.width ?? 1080))
                    let pixelHeight = Int(abs(transformed?.height ?? 1920))
                    let thumbnail = CameraController.makeVideoThumbnail(url: outputFileURL, duration: duration)
                    result = .success(VideoCaptureOutput(
                        fileURL: outputFileURL, duration: duration, hasAudio: hasAudio,
                        capturedAt: Date(), thumbnailJPEG: thumbnail,
                        pixelWidth: max(1, pixelWidth), pixelHeight: max(1, pixelHeight),
                        depthRecording: depthRecording
                    ))
                } else {
                    result = .failure(CameraControllerError.recordingFailed("The recorded video could not be read."))
                }
            } else {
                result = .failure(CameraControllerError.recordingFailed(error?.localizedDescription ?? "Video recording failed."))
            }
            if case .failure = result {
                try? FileManager.default.removeItem(at: outputFileURL)
                if let depthRecording {
                    try? FileManager.default.removeItem(at: depthRecording.frameFileURL.deletingLastPathComponent())
                }
            }

            self.onMain {
                self.isRecording = false
                self.onVideoFinished?(result)
            }
        }
    }
}

// MARK: - LiDAR depth streaming

extension CameraController: AVCaptureDepthDataOutputDelegate {
    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData, timestamp: CMTime, connection: AVCaptureConnection) {
        guard depthRecordingActive else { return }
        // The active depth format is selected as DepthFloat16 in applyConfigurationLocked.
        // AVDepthData.converting(toDepthDataType:) is non-optional in current SDK interfaces, so
        // take the delivered map directly and refuse anything unexpected rather than crash.
        let map = depthData.depthDataMap
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat16 else { return }
        let width = CVPixelBufferGetWidth(map)
        let height = CVPixelBufferGetHeight(map)
        guard width > 0, height > 0, let millimetres = Self.depthMillimetres(from: map) else { return }
        if depthWriter == nil {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("FieldCam-depth-\(UUID().uuidString)", isDirectory: true)
            do {
                depthWriter = try DepthFrameWriter(
                    directoryURL: directory, width: width, height: height,
                    accuracy: String(describing: depthData.depthDataAccuracy),
                    quality: String(describing: depthData.depthDataQuality),
                    isFiltered: depthData.isDepthDataFiltered,
                    intrinsics: Self.depthIntrinsics(from: depthData)
                )
                DiagnosticJournal.shared.record("depth", "started \(width)x\(height) bytesPerFrame=\(width * height * 2)")
            } catch {
                DiagnosticJournal.shared.record("depth", "writer unavailable: \(error.localizedDescription)", level: .error)
                depthRecordingActive = false
                return
            }
        }
        let pts = CMTimeGetSeconds(timestamp)
        do {
            try depthWriter?.append(
                timestamp: Date(), presentationTimeSeconds: pts.isFinite ? pts : nil,
                depthMillimetres: millimetres
            )
        } catch {
            DiagnosticJournal.shared.record("depth", "write failed: \(error.localizedDescription)", level: .error)
            depthRecordingActive = false
            depthWriter?.cancel()
            depthWriter = nil
        }
        _ = output
        _ = connection
    }

    private static func depthIntrinsics(from depthData: AVDepthData) -> DepthCameraIntrinsics? {
        guard let calibration = depthData.cameraCalibrationData else { return nil }
        let matrix = calibration.intrinsicMatrix
        let reference = calibration.intrinsicMatrixReferenceDimensions
        guard reference.width > 0, reference.height > 0 else { return nil }
        let fx = Double(matrix.columns.0.x)
        let fy = Double(matrix.columns.1.y)
        let cx = Double(matrix.columns.2.x)
        let cy = Double(matrix.columns.2.y)
        guard fx.isFinite, fy.isFinite, cx.isFinite, cy.isFinite, fx > 0, fy > 0 else { return nil }
        return DepthCameraIntrinsics(
            fxPixels: fx, fyPixels: fy, cxPixels: cx, cyPixels: cy,
            referenceWidth: Int(reference.width.rounded()),
            referenceHeight: Int(reference.height.rounded())
        )
    }

    private static func depthMillimetres(from buffer: CVPixelBuffer) -> [UInt16]? {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let wordsPerRow = CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<UInt16>.stride
        var result = [UInt16](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = base.assumingMemoryBound(to: UInt16.self).advanced(by: y * wordsPerRow)
            for x in 0..<width {
                let value = Float(Float16(bitPattern: row[x]))
                if value.isFinite, value > 0.05, value < 65.5 {
                    result[y * width + x] = UInt16((value * 1000).rounded())
                }
            }
        }
        return result
    }
}
