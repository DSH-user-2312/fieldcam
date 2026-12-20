import Foundation
import Combine

@MainActor
final class CaptureDetailModel: ObservableObject {
    @Published private(set) var loaded: LoadedCapture?
    @Published private(set) var isLoading = false
    @Published private(set) var isExporting = false
    @Published var loadError: String?
    @Published var actionMessage: String?

    private var loadedZipPath: String?

    func load(zipURL: URL) async {
        if loaded != nil, loadedZipPath == zipURL.path { return }
        if isLoading { return }
        isLoading = true
        loadError = nil
        do {
            let capture = try await Task.detached(priority: .userInitiated) {
                try CaptureBundleLoader.load(zipURL: zipURL)
            }.value
            loaded = capture
            loadedZipPath = zipURL.path
        } catch {
            loadError = error.localizedDescription
            loaded = nil
        }
        isLoading = false
    }

    func reload(zipURL: URL) async {
        loaded = nil
        loadedZipPath = nil
        await load(zipURL: zipURL)
    }

    /// Returns true when the media was successfully added to the Photos library.
    func exportMediaToPhotos() async -> Bool {
        guard let capture = loaded, !isExporting else { return false }
        isExporting = true
        defer { isExporting = false }
        do {
            try await PhotoLibraryExporter.saveToPhotos(mediaURL: capture.mediaURL, isVideo: capture.manifest.kind == .video)
            return true
        } catch {
            actionMessage = error.localizedDescription
            return false
        }
    }

    func mediaURL() -> URL? {
        loaded?.mediaURL
    }

    deinit {
        if let directory = loaded?.extractionDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
