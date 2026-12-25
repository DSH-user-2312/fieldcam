import Foundation
import Combine

@MainActor
final class CaptureDetailModel: ObservableObject {
    @Published private(set) var loaded: LoadedCapture?
    @Published private(set) var isLoading = false
    @Published private(set) var isExporting = false
    @Published var loadError: String?
    @Published var actionMessage: String?
    @Published private(set) var isAnalyzingAltitude = false
    @Published private(set) var altitudeAnalysisProgress = 0.0
    @Published private(set) var altitudeAnalysisStatus: String?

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

    /// Runs the optional, on-device GPS/barometer altitude reconstruction and writes the
    /// separate derived files into the capture ZIP. Returns the rewritten archive size so the
    /// library record can be synced; original sample files are never edited.
    func analyzeAltitude() async throws -> Int64? {
        guard let loaded, !isAnalyzingAltitude else { return nil }
        if loaded.locationDataOmitted || loaded.sensorDataOmitted {
            throw CaptureDetailAnalysisError.datasetTooLarge
        }
        guard !loaded.locationSamples.isEmpty else { throw CaptureDetailAnalysisError.missingLocationData }
        guard !loaded.sensorSamples.isEmpty else { throw CaptureDetailAnalysisError.missingSensorData }

        isAnalyzingAltitude = true
        altitudeAnalysisProgress = 0.05
        altitudeAnalysisStatus = "Fusing GPS altitude with the barometer…"
        defer {
            isAnalyzingAltitude = false
            altitudeAnalysisStatus = nil
        }

        let captureId = loaded.manifest.id
        let locations = loaded.locationSamples
        let sensors = loaded.sensorSamples
        let zipURL = loaded.zipURL
        let extractionDirectory = loaded.extractionDirectory

        let document = try await Task.detached(priority: .userInitiated) {
            try AltitudeFusion.analyze(captureId: captureId, locations: locations, sensors: sensors)
        }.value
        altitudeAnalysisProgress = 0.55
        altitudeAnalysisStatus = "Writing separate reconstructed-altitude files…"

        let result = try await Task.detached(priority: .userInitiated) {
            try CaptureAnalysisArchive.installReconstructedAltitude(
                document, in: zipURL, extractedDirectory: extractionDirectory
            )
        }.value
        altitudeAnalysisProgress = 0.9
        altitudeAnalysisStatus = "Reloading the reconstructed result…"
        await reload(zipURL: zipURL)
        altitudeAnalysisProgress = 1.0
        return result.archiveByteSize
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

}

enum CaptureDetailAnalysisError: LocalizedError {
    case missingLocationData
    case missingSensorData
    case datasetTooLarge

    var errorDescription: String? {
        switch self {
        case .missingLocationData:
            return "Altitude analysis needs recorded GPS fixes. This capture has no location samples."
        case .missingSensorData:
            return "Altitude analysis needs barometer readings in the motion-sensor stream. This capture has none."
        case .datasetTooLarge:
            return "This is a long capture whose samples were kept on disk for the viewer. Streaming analysis is not available yet; no data was changed."
        }
    }
}
