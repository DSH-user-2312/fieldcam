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
    let fileName: String
    let contentType: String
    let pixelWidth: Int
    let pixelHeight: Int

    init(
        data: Data,
        duration: TimeInterval,
        hasAudio: Bool,
        capturedAt: Date,
        thumbnailJPEG: Data?,
        fileName: String = "video.mov",
        contentType: String = "video/quicktime",
        pixelWidth: Int = 1080,
        pixelHeight: Int = 1920
    ) {
        self.data = data
        self.duration = duration
        self.hasAudio = hasAudio
        self.capturedAt = capturedAt
        self.thumbnailJPEG = thumbnailJPEG
        self.fileName = fileName
        self.contentType = contentType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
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
