import Foundation
import AVFoundation
import UIKit
import Combine

enum CameraPosition: String {
    case back
    case front

    var avPosition: AVCaptureDevice.Position {
        self == .back ? .back : .front
    }

    var label: String {
        self == .back ? "Back camera" : "Front camera"
    }
}

enum CameraLens: String {
    case wide
    case ultraWide

    var label: String {
        self == .wide ? "Wide" : "Ultra Wide"
    }
}

struct PhotoCaptureOutput {
    let data: Data
    let capturedAt: Date
}

struct VideoCaptureOutput {
    let data: Data
    let duration: TimeInterval
    let hasAudio: Bool
    let capturedAt: Date
    let thumbnailJPEG: Data?
}

enum CameraControllerError: Error, LocalizedError {
    case configuration(String)
    case notReady
    case captureFailed(String)
    case recordingFailed(String)

    var errorDescription: String? {
        switch self {
        case .configuration(let message): return message
        case .notReady: return "The camera is not ready yet."
        case .captureFailed(let message): return message
        case .recordingFailed(let message): return message
        }
    }
}

/// AVFoundation camera pipeline: photo capture, 1080p movie recording with optional audio,
/// lens switching, zoom, focus/exposure, flash and torch.
final class CameraController: NSObject, ObservableObject {
    static let maximumVideoDuration: TimeInterval = 60

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.fieldcam.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()

    // Session-queue-owned state.
    private var configured = false
    private var desiredPosition: CameraPosition = .back
    private var desiredLens: CameraLens = .wide
    private var desiredZoom: CGFloat = 1.0
    private var desiredVideoMode = false
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var activeDevice: AVCaptureDevice?
    private var pendingPhotoCompletion: ((Result<PhotoCaptureOutput, Error>) -> Void)?
    private var recordingOutputURL: URL?
    private var recordingStartDate: Date?
    private var recordingHasAudio = false

    // UI-facing state (main thread).
    @Published private(set) var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var isRunning = false
    @Published private(set) var isConfigured = false
    @Published private(set) var isUnavailable = false
    @Published private(set) var position: CameraPosition = .back
    @Published private(set) var lens: CameraLens = .wide
    @Published private(set) var availableLenses: [CameraLens] = [.wide]
    @Published private(set) var zoomFactor: CGFloat = 1.0
    @Published private(set) var maxZoomFactor: CGFloat = 5.0
    @Published private(set) var isRecording = false
    @Published private(set) var isCapturingPhoto = false
    @Published private(set) var isTorchOn = false
    @Published private(set) var videoMode = false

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
        if lens == .ultraWide, let ultraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
            return ultraWide
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private static func lensOptions(for position: CameraPosition) -> [CameraLens] {
        if position == .back, AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil {
            return [.ultraWide, .wide]
        }
        return [.wide]
    }

    private static func maxZoom(for lens: CameraLens, position: CameraPosition, device: AVCaptureDevice?) -> CGFloat {
        let uiCap: CGFloat = lens == .ultraWide ? 2.0 : (position == .front ? 4.0 : 5.0)
        let deviceCap = CGFloat(device?.activeFormat.videoMaxZoomFactor ?? uiCap)
        return max(1.0, min(uiCap, deviceCap))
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
        guard let device = Self.device(for: desiredPosition, lens: desiredLens) else {
            configured = false
            onMain {
                self.isUnavailable = true
                self.isConfigured = false
                self.isRunning = false
                self.onError?("No camera is available on this device. Turn on Simulator Mode in Settings to test without camera hardware.")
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

        let preset: AVCaptureSession.Preset = desiredVideoMode ? .hd1920x1080 : .photo
        if session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }
        movieOutput.maxRecordedDuration = CMTime(seconds: Self.maximumVideoDuration, preferredTimescale: 600)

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
        session.commitConfiguration()
        activeDevice = device

        let maxZoom = Self.maxZoom(for: desiredLens, position: desiredPosition, device: device)
        let clampedZoom = max(1.0, min(desiredZoom, maxZoom))
        do {
            try device.lockForConfiguration()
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

        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if let connection = movieOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }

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
        onMain {
            self.isConfigured = true
            self.isUnavailable = false
            self.isRunning = running
            self.position = snapshotPosition
            self.lens = snapshotLens
            self.availableLenses = snapshotLenses
            self.maxZoomFactor = snapshotMaxZoom
            self.zoomFactor = snapshotZoom
            self.videoMode = snapshotVideo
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

    func capturePhoto(flash: FlashSetting, completion: @escaping (Result<PhotoCaptureOutput, Error>) -> Void) {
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
            if let connection = self.photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            self.pendingPhotoCompletion = completion
            self.onMain { self.isCapturingPhoto = true }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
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
            if let connection = self.movieOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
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

            var succeeded = error == nil
            if let nsError = error as NSError?, (nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true {
                succeeded = true
            }

            let result: Result<VideoCaptureOutput, Error>
            if succeeded {
                if let data = try? Data(contentsOf: outputFileURL, options: .mappedIfSafe), !data.isEmpty {
                    let elapsed = start.map { Date().timeIntervalSince($0) } ?? 0
                    let duration = max(0.2, min(elapsed, CameraController.maximumVideoDuration))
                    let thumbnail = CameraController.makeVideoThumbnail(url: outputFileURL, duration: duration)
                    result = .success(VideoCaptureOutput(data: data, duration: duration, hasAudio: hasAudio, capturedAt: Date(), thumbnailJPEG: thumbnail))
                } else {
                    result = .failure(CameraControllerError.recordingFailed("The recorded video could not be read."))
                }
            } else {
                result = .failure(CameraControllerError.recordingFailed(error?.localizedDescription ?? "Video recording failed."))
            }
            try? FileManager.default.removeItem(at: outputFileURL)

            self.onMain {
                self.isRecording = false
                self.onVideoFinished?(result)
            }
        }
    }
}
