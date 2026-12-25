import Foundation
import AVFoundation
import UIKit
import Combine
import SwiftUI

/// Virtual camera device compiled only into the FieldCamVirtualDevice target.
/// It mirrors the production CameraController API (permissions, start/stop, lens/zoom controls,
/// photo output and movie output) but synthesizes all media through SimulatedSceneRenderer.
final class CameraController: NSObject, ObservableObject {
    private let device = VirtualDeviceConfiguration.shared

    // UI-facing state.
    @Published private(set) var authorizationStatus: AVAuthorizationStatus = .authorized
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
    @Published private(set) var luminance: Double?
    /// The virtual device synthesizes images but has no LiDAR; always report depth unavailable.
    @Published private(set) var depthRecordingAvailable = false

    var onPhotoCaptured: ((Result<PhotoCaptureOutput, Error>) -> Void)?
    var onVideoStarted: (() -> Void)?
    var onVideoFinished: ((Result<VideoCaptureOutput, Error>) -> Void)?
    var onAuthorizationChanged: ((AVAuthorizationStatus) -> Void)?
    var onStateChanged: (() -> Void)?
    var onError: ((String) -> Void)?

    private var desiredPosition: CameraPosition = .back
    private var desiredLens: CameraLens = .wide
    private var desiredZoom: CGFloat = 1.0
    private var desiredVideoMode = false
    private var desiredVideoResolution: VideoResolution = .hd1080
    private var desiredVideoFrameRate: VideoFrameRate = .fps30
    private var exposureBias: Double = 0
    private var focusPoint: CGPoint?
    private var recordingStartDate: Date?

    /// Virtual recordings are rendered after Stop; this estimates the encoded size while recording.
    var recordingFileSizeBytes: Int64 {
        guard let start = recordingStartDate else { return 0 }
        return Int64(max(0, Date().timeIntervalSince(start)) * 300_000)
    }

    /// The virtual device synthesizes images and records no LiDAR depth stream.
    var recordingDepthFileSizeBytes: Int64 { 0 }

    // MARK: Preview

    /// Production-equivalent hook: CameraScreen previews through this method for both device backends.
    func makePreviewView(onTap: @escaping (CGPoint, CGPoint) -> Void) -> AnyView {
        AnyView(VirtualCameraPreview(controller: self, onTap: onTap))
    }

    private var displayZoom: Double {
        Double(lensMagnifications[lens] ?? 1.0) * Double(zoomFactor)
    }

    func previewImage(at date: Date) -> UIImage {
        let config = device.simulation
        return SimulatedSceneRenderer.image(
            size: CGSize(width: 540, height: 960),
            elapsed: max(0, date.timeIntervalSince(device.bootDate)),
            zoom: displayZoom,
            position: position,
            timestamp: date,
            exposureBias: exposureBias,
            latitude: config.baseLatitude,
            longitude: config.baseLongitude
        )
    }

    // MARK: Lifecycle

    func start() {
        authorizationStatus = .authorized
        onAuthorizationChanged?(.authorized)
        isConfigured = true
        isRunning = true
        isUnavailable = false
        applyCurrentConfiguration()
        onStateChanged?()
    }

    func stop() {
        if isRecording {
            finishVideoRecording()
        }
        isRunning = false
        onStateChanged?()
    }

    private func applyCurrentConfiguration() {
        let lenses: [CameraLens] = desiredPosition == .back ? [.ultraWide, .wide, .telephoto] : [.wide]
        availableLenses = lenses
        lensMagnifications = Dictionary(uniqueKeysWithValues: lenses.map { lens in
            let magnification: CGFloat
            switch lens {
            case .ultraWide: magnification = 0.5
            case .wide: magnification = 1.0
            case .telephoto: magnification = 2.5
            }
            return (lens, magnification)
        })
        if !availableLenses.contains(desiredLens) {
            desiredLens = .wide
        }
        let maxZoom = maximumZoom(for: desiredLens, position: desiredPosition)
        maxZoomFactor = maxZoom
        let clampedZoom = max(1.0, min(desiredZoom, maxZoom))
        desiredZoom = clampedZoom
        position = desiredPosition
        lens = desiredLens
        zoomFactor = clampedZoom
        videoMode = desiredVideoMode
    }

    /// Mirrors the real iPhone 12 Pro Max profile: 5× device zoom for wide and the 2.5×
    /// telephoto (12.5× display), 2× for the 0.5× ultra-wide (1× display), 4× front.
    private func maximumZoom(for lens: CameraLens, position: CameraPosition) -> CGFloat {
        if position == .front { return 4.0 }
        switch lens {
        case .ultraWide: return 2.0
        case .wide, .telephoto: return 5.0
        }
    }

    // MARK: Controls

    func setVideoMode(_ enabled: Bool) {
        desiredVideoMode = enabled
        if isConfigured {
            videoMode = enabled
            onStateChanged?()
        }
    }

    /// Mirrors the production controller's API. Virtual capture has no LiDAR depth output, so the
    /// requested preference is accepted but the published availability stays false.
    func setDepthRecordingEnabled(_ enabled: Bool) {
        _ = enabled
        depthRecordingAvailable = false
    }

    func setVideoRotationAngle(_ angle: CGFloat) {
        // The synthetic scene is authored in portrait; interface orientation is handled by the shared SwiftUI layout.
    }

    func setVideoConfiguration(resolution: VideoResolution, frameRate: VideoFrameRate) {
        desiredVideoResolution = resolution
        desiredVideoFrameRate = frameRate
        if !isRecording {
            videoFrameRate = frameRate.rawValue
            onStateChanged?()
        }
    }

    func switchCamera(completion: ((CameraPosition) -> Void)? = nil) {
        desiredPosition = desiredPosition == .back ? .front : .back
        desiredLens = .wide
        desiredZoom = 1.0
        if isConfigured {
            applyCurrentConfiguration()
            onStateChanged?()
        }
        completion?(desiredPosition)
    }

    func selectLens(_ lens: CameraLens, zoom: CGFloat, completion: (() -> Void)? = nil) {
        guard isConfigured else {
            completion?()
            return
        }
        desiredLens = availableLenses.contains(lens) ? lens : .wide
        desiredZoom = zoom
        applyCurrentConfiguration()
        onStateChanged?()
        completion?()
    }

    func setZoomFactor(_ factor: CGFloat) {
        guard isConfigured else { return }
        let maxZoom = maximumZoom(for: desiredLens, position: desiredPosition)
        desiredZoom = max(1.0, min(factor, maxZoom))
        zoomFactor = desiredZoom
    }

    func setExposureBias(_ bias: Float) {
        guard isConfigured else { return }
        exposureBias = max(-2.0, min(Double(bias), 2.0))
    }

    func focusAndExpose(at devicePoint: CGPoint) {
        guard isConfigured else { return }
        focusPoint = devicePoint
    }

    func setTorch(enabled: Bool) {
        guard isConfigured else { return }
        isTorchOn = enabled && desiredVideoMode
    }

    // MARK: Photo capture

    func capturePhoto(flash: FlashSetting, nightMode: Bool = false, completion: @escaping (Result<PhotoCaptureOutput, Error>) -> Void) {
        guard isConfigured, isRunning, !isCapturingPhoto else {
            completion(.failure(CameraControllerError.notReady))
            return
        }
        isCapturingPhoto = true
        let captureDate = Date()
        let config = device.simulation
        let imageData = SimulatedSceneRenderer.photoJPEG(
            elapsed: max(0, captureDate.timeIntervalSince(device.bootDate)),
            zoom: displayZoom,
            position: position,
            timestamp: captureDate,
            exposureBias: exposureBias,
            latitude: config.baseLatitude,
            longitude: config.baseLongitude
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self = self else { return }
            self.isCapturingPhoto = false
            guard let data = imageData, !data.isEmpty else {
                completion(.failure(CameraControllerError.captureFailed("The virtual camera produced no photo data.")))
                return
            }
            let result = Result<PhotoCaptureOutput, Error>.success(PhotoCaptureOutput(data: data, capturedAt: captureDate))
            self.onPhotoCaptured?(result)
            completion(result)
        }
    }

    // MARK: Video recording

    func startVideoRecording(completion: @escaping (Error?) -> Void) {
        guard isConfigured, isRunning, desiredVideoMode else {
            completion(CameraControllerError.notReady)
            return
        }
        guard !isRecording else {
            completion(nil)
            return
        }
        recordingStartDate = Date()
        isRecording = true
        completion(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRecording else { return }
            self.onVideoStarted?()
        }
    }

    func stopVideoRecording() {
        finishVideoRecording()
    }

    private func finishVideoRecording() {
        guard let start = recordingStartDate else { return }
        recordingStartDate = nil
        isRecording = false

        let end = Date()
        let options = VirtualDeviceConfiguration.shared
        let config = options.simulation
        let duration = max(0.2, end.timeIntervalSince(start))
        let startElapsed = max(0, start.timeIntervalSince(device.bootDate))
        let zoom = displayZoom
        let capturePosition = position
        let bias = exposureBias
        let outputSize = CGSize(width: desiredVideoResolution.pixelWidth, height: desiredVideoResolution.pixelHeight)
        let outputFPS = Int32(desiredVideoFrameRate.rawValue)
        let thumbnail = SimulatedSceneRenderer.thumbnailJPEG(
            elapsed: startElapsed + 0.2,
            zoom: zoom,
            position: capturePosition,
            timestamp: start.addingTimeInterval(0.2),
            latitude: config.baseLatitude,
            longitude: config.baseLongitude
        )
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("FieldCam-VirtualVideo-\(UUID().uuidString).mp4")
        Task { [weak self] in
            guard let self else { return }
            do {
                let fileURL = try await SimulatedSceneRenderer.renderVideo(
                    to: tempURL,
                    duration: duration,
                    fps: outputFPS,
                    size: outputSize,
                    startDate: start,
                    startElapsed: startElapsed,
                    zoom: zoom,
                    position: capturePosition,
                    exposureBias: bias,
                    latitude: config.baseLatitude,
                    longitude: config.baseLongitude
                )
                let output = VideoCaptureOutput(
                    fileURL: fileURL,
                    duration: duration,
                    hasAudio: false,
                    capturedAt: Date(),
                    thumbnailJPEG: thumbnail,
                    fileName: "video.mp4",
                    contentType: "video/mp4",
                    pixelWidth: Int(outputSize.width),
                    pixelHeight: Int(outputSize.height)
                )
                await MainActor.run {
                    self.onVideoFinished?(.success(output))
                }
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                await MainActor.run {
                    self.onVideoFinished?(.failure(CameraControllerError.recordingFailed(error.localizedDescription)))
                }
            }
        }
    }
}
