import Foundation
import Combine

@MainActor
final class CaptureDetailModel: ObservableObject {
    @Published private(set) var loaded: LoadedCapture?
    @Published private(set) var isLoading = false { didSet { publishBusyState() } }
    @Published private(set) var isExporting = false { didSet { publishBusyState() } }
    @Published var loadError: String?
    @Published var actionMessage: String?
    @Published private(set) var isAnalyzingAltitude = false { didSet { publishBusyState() } }
    @Published private(set) var altitudeAnalysisProgress = 0.0
    @Published private(set) var altitudeAnalysisStatus: String?
    @Published private(set) var isAnalyzingSpatial = false { didSet { publishBusyState() } }
    @Published private(set) var spatialAnalysisProgress = 0.0
    @Published private(set) var spatialAnalysisStatus: String?

    private var loadedZipPath: String?
    private weak var app: AppEnvironment?
    /// Set when the detail view is gone; busy work defers deletion until it is safe.
    private var wantsUnload = false

    /// True while a viewer job still needs its extracted copy (including unload-blocking work).
    var isWorking: Bool { isLoading || isExporting || isAnalyzingAltitude || isAnalyzingSpatial }

    /// The view supplies its environment object so jobs that outlive the screen keep the
    /// global Clear Cache guard accurate until they finish.
    func attach(app: AppEnvironment) {
        self.app = app
        wantsUnload = false
        publishBusyState()
    }

    private func publishBusyState() {
        app?.isViewerProcessing = isWorking
        if !isWorking && wantsUnload { unloadIfPossible() }
    }

    func load(zipURL: URL, force: Bool = false) async {
        if !force, loaded != nil, loadedZipPath == zipURL.path { return }
        if isLoading { return }
        isLoading = true
        loadError = nil
        let previous = loaded
        do {
            let capture = try await Task.detached(priority: .userInitiated) {
                try CaptureBundleLoader.load(zipURL: zipURL)
            }.value
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: capture.extractionDirectory)
                // A forced reload reused (and replaced) the old extraction directory.
                if let previous, previous.extractionDirectory == capture.extractionDirectory {
                    loaded = nil
                    loadedZipPath = nil
                }
                isLoading = false
                return
            }
            loaded = capture
            loadedZipPath = zipURL.path
            if let previous, previous.extractionDirectory != capture.extractionDirectory {
                try? FileManager.default.removeItem(at: previous.extractionDirectory)
            }
        } catch {
            loadError = error.localizedDescription
            loaded = nil
            loadedZipPath = nil
            if let previous { try? FileManager.default.removeItem(at: previous.extractionDirectory) }
        }
        isLoading = false
    }

    /// Removes the viewer's extracted copy when leaving the detail screen. It can always be
    /// re-extracted from the capture ZIP; the archive in Captures/ is never touched. If a
    /// load/analysis/export is still using it, deletion is deferred until that work ends.
    func unload() {
        wantsUnload = true
        unloadIfPossible()
    }

    private func unloadIfPossible() {
        guard wantsUnload, !isWorking else { return }
        if let loaded { try? FileManager.default.removeItem(at: loaded.extractionDirectory) }
        loaded = nil
        loadedZipPath = nil
        loadError = nil
        wantsUnload = false
    }

    func reload(zipURL: URL) async {
        await load(zipURL: zipURL, force: true)
    }

    /// Runs the optional, on-device GPS/barometer altitude reconstruction and writes the
    /// separate derived files into the capture ZIP. Returns the rewritten archive size so the
    /// library record can be synced; original sample files are never edited.
    func analyzeAltitude() async throws -> Int64? {
        guard let loaded, !isAnalyzingAltitude, !isAnalyzingSpatial else { return nil }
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
        DiagnosticJournal.shared.record("analysis", "altitude start archiveBytes=\(Self.fileBytes(zipURL)) locations=\(locations.count) sensors=\(sensors.count) freeBytes=\(DeviceStorage.availableBytes(at: zipURL) ?? -1)")

        let document = try await Task.detached(priority: .userInitiated) {
            try AltitudeFusion.analyze(captureId: captureId, locations: locations, sensors: sensors)
        }.value
        DiagnosticJournal.shared.record("analysis", "altitude computed samples=\(document.samples.count) anchors=\(document.summary.matchedGPSAnchorCount)")
        altitudeAnalysisProgress = 0.55
        altitudeAnalysisStatus = "Writing separate reconstructed-altitude files…"

        let result = try await Task.detached(priority: .userInitiated) {
            try CaptureAnalysisArchive.installReconstructedAltitude(
                document, in: zipURL, extractedDirectory: extractionDirectory
            )
        }.value
        DiagnosticJournal.shared.record("analysis", "altitude installed archiveBytes=\(result.archiveByteSize)")
        altitudeAnalysisProgress = 0.9
        altitudeAnalysisStatus = "Reloading the reconstructed result…"
        await reload(zipURL: zipURL)
        DiagnosticJournal.shared.record("analysis", "altitude complete")
        altitudeAnalysisProgress = 1.0
        return result.archiveByteSize
    }


    /// Runs optional on-device sparse frame-translation analysis over sampled video frames. LiDAR
    /// depth gives an approximate metric scale when present; otherwise GPS speed may supply a
    /// low-confidence fallback. Direction is image-plane only, not a world bearing. Only derived
    /// JSON/CSV files and the shared analysis index are written into the capture ZIP.
    func analyzeSpatial() async throws -> Int64? {
        guard let loaded, !isAnalyzingSpatial, !isAnalyzingAltitude else { return nil }
        guard loaded.manifest.kind == .video else { throw CaptureDetailAnalysisError.notVideo }

        isAnalyzingSpatial = true
        spatialAnalysisProgress = 0.03
        spatialAnalysisStatus = "Reading video frames and matching depth…"
        defer {
            isAnalyzingSpatial = false
            spatialAnalysisStatus = nil
        }

        let captureId = loaded.manifest.id
        let window = loaded.manifest.window
        let mediaURL = loaded.mediaURL
        let depth = loaded.depthRecording
        let locations = loaded.locationSamples
        let sensors = loaded.sensorSamples
        let zipURL = loaded.zipURL
        let extractionDirectory = loaded.extractionDirectory
        DiagnosticJournal.shared.record("analysis", "motion start archiveBytes=\(Self.fileBytes(zipURL)) locations=\(locations.count) sensors=\(sensors.count) depthFrames=\(depth?.frames.count ?? 0) durationSeconds=\(String(format: "%.2f", window.durationSeconds)) freeBytes=\(DeviceStorage.availableBytes(at: zipURL) ?? -1)")

        let progressHandler: (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.isAnalyzingSpatial else { return }
                self.spatialAnalysisProgress = 0.05 + max(0, min(1, fraction)) * 0.5
                self.spatialAnalysisStatus = "Registering video frames… \(Int((fraction * 100).rounded()))%"
            }
        }

        let output = try await Task.detached(priority: .userInitiated) {
            try SpatialMotionExtractor.extract(
                mediaURL: mediaURL, window: window, depth: depth,
                locationSamples: locations, sensorSamples: sensors,
                progress: progressHandler
            )
        }.value
        DiagnosticJournal.shared.record("analysis", "motion extracted sampledFrames=\(output.sampledFrameCount) observations=\(output.observations.count) durationSeconds=\(String(format: "%.2f", output.videoDurationSeconds))")
        spatialAnalysisProgress = 0.6
        spatialAnalysisStatus = "Computing sparse speed estimate, image shift and confidence…"

        let document = try await Task.detached(priority: .userInitiated) {
            try ReconstructedVelocityAnalyzer.analyze(
                captureId: captureId,
                observations: output.observations,
                videoDurationSeconds: output.videoDurationSeconds
            )
        }.value
        DiagnosticJournal.shared.record("analysis", "motion computed samples=\(document.samples.count) depthBacked=\(document.summary.depthBackedCount) gpsScaled=\(document.summary.gpsScaledCount) skipped=\(document.summary.skippedObservationCount)")
        spatialAnalysisProgress = 0.78
        spatialAnalysisStatus = "Writing separate reconstructed-motion files…"

        let result = try await Task.detached(priority: .userInitiated) {
            try CaptureAnalysisArchive.installReconstructedVelocity(
                document, in: zipURL, extractedDirectory: extractionDirectory
            )
        }.value
        DiagnosticJournal.shared.record("analysis", "motion installed archiveBytes=\(result.archiveByteSize)")
        spatialAnalysisProgress = 0.92
        spatialAnalysisStatus = "Reloading the reconstructed motion…"
        await reload(zipURL: zipURL)
        DiagnosticJournal.shared.record("analysis", "motion complete")
        spatialAnalysisProgress = 1.0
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

    private static func fileBytes(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

enum CaptureDetailAnalysisError: LocalizedError {
    case missingLocationData
    case missingSensorData
    case datasetTooLarge
    case notVideo

    var errorDescription: String? {
        switch self {
        case .missingLocationData:
            return "Altitude analysis needs recorded GPS fixes. This capture has no location samples."
        case .missingSensorData:
            return "Altitude analysis needs barometer readings in the motion-sensor stream. This capture has none."
        case .datasetTooLarge:
            return "This is a long capture whose samples were kept on disk for the viewer. Streaming analysis is not available yet; no data was changed."
        case .notVideo:
            return "Spatial motion reconstruction needs a video capture; photos have no frame sequence."
        }
    }
}
