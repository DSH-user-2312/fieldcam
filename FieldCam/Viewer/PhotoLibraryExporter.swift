import Foundation
import Photos

enum PhotoLibraryExportError: Error, LocalizedError {
    case denied
    case missingMedia
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .denied: return "FieldCam does not have permission to add to your photo library. Allow “Add Photos Only” access in iOS Settings."
        case .missingMedia: return "The media file is not available. Reopen the capture and try again."
        case .failed(let message): return "Saving to Photos failed: \(message)"
        }
    }
}

enum PhotoLibraryExporter {
    /// Saves a video (or photo) file into the system Photos library using add-only authorization.
    static func saveToPhotos(mediaURL: URL, isVideo: Bool) async throws {
        guard FileManager.default.fileExists(atPath: mediaURL.path) else {
            throw PhotoLibraryExportError.missingMedia
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryExportError.denied
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                if isVideo {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: mediaURL)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: mediaURL)
                }
            }
        } catch {
            throw PhotoLibraryExportError.failed(error.localizedDescription)
        }
    }
}
