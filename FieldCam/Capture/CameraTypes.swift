import Foundation
import AVFoundation

// Shared value types for the camera backend. Both the production AVFoundation backend and
// the separate virtual-device backend expose the same camera-facing API to the app.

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

/// Live state of the optional GPS-independent pedometer speed estimate.
enum EstimatedVelocityStatus: Equatable {
    case off
    case waiting
    case tracking
    case stale
    /// Pedometer unavailable, unsupported on this device, or the scenario is not step based.
    case unavailable
}

enum CameraLens: String, Hashable {
    case ultraWide
    case wide
    case telephoto

    var label: String {
        switch self {
        case .ultraWide: return "Ultra Wide"
        case .wide: return "Wide"
        case .telephoto: return "Telephoto"
        }
    }
}

struct PhotoCaptureOutput {
    let data: Data
    let capturedAt: Date
}

struct VideoCaptureOutput {
    /// The finished movie on disk. The capture pipeline streams it into the ZIP and the caller removes it
    /// after the archive has been saved.
    let fileURL: URL
    let duration: TimeInterval
    let hasAudio: Bool
    let capturedAt: Date
    let thumbnailJPEG: Data?
    let fileName: String
    let contentType: String
    let pixelWidth: Int
    let pixelHeight: Int
    /// Optional LiDAR depth stream captured alongside this movie; its temp directory must be removed by the caller.
    let depthRecording: DepthRecordingInput?

    init(
        fileURL: URL,
        duration: TimeInterval,
        hasAudio: Bool,
        capturedAt: Date,
        thumbnailJPEG: Data?,
        fileName: String = "video.mov",
        contentType: String = "video/quicktime",
        pixelWidth: Int = 1080,
        pixelHeight: Int = 1920,
        depthRecording: DepthRecordingInput? = nil
    ) {
        self.fileURL = fileURL
        self.duration = duration
        self.hasAudio = hasAudio
        self.capturedAt = capturedAt
        self.thumbnailJPEG = thumbnailJPEG
        self.fileName = fileName
        self.contentType = contentType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.depthRecording = depthRecording
    }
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
