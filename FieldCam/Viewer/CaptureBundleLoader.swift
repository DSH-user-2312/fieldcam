import Foundation

enum CaptureBundleLoaderError: Error, LocalizedError {
    case missingManifest
    case missingMedia(String)

    var errorDescription: String? {
        switch self {
        case .missingManifest: return "This ZIP archive is not a FieldCam capture (manifest.json is missing)."
        case .missingMedia(let path): return "The capture media file is missing from the archive: \(path)."
        }
    }
}

/// Everything extracted from one capture ZIP for viewing and export.
struct LoadedCapture: Sendable {
    let manifest: CaptureManifest
    let extractionDirectory: URL
    let mediaURL: URL
    let locationSamples: [LocationSample]
    let headingSamples: [HeadingSample]
    let orientationSamples: [OrientationSample]
    let sensorSamples: [SensorSample]
    let zipURL: URL
    /// Very large captures keep their charts/rows out of memory; the manifest and raw files still load.
    let locationDataOmitted: Bool
    let orientationDataOmitted: Bool
    let sensorDataOmitted: Bool
    /// Optional post-capture altitude reconstruction stored in this archive.
    let reconstructedAltitude: ReconstructedAltitudeDocument?
    /// Optional phase-2 LiDAR depth index; the frame data stays on disk inside this archive's extraction.
    let depthRecording: DepthRecordingIndexDocument?
    /// Optional post-capture sparse motion/velocity reconstruction stored in this archive.
    let reconstructedVelocity: ReconstructedVelocityDocument?
}

enum CaptureBundleLoader {
    /// Above these limits the viewer keeps sidecar data on disk and shows manifest summaries instead.
    static let maximumLoadedSamples = 50_000
    static let maximumLoadedSidecarBytes = 64 * 1024 * 1024

    /// Opens a capture ZIP, verifies CRC-32/sizes via ZipArchiveReader, extracts it to a temp folder and decodes
    /// the data files that are small enough for charts. Large files remain available in the Files tab.
    static func load(zipURL: URL) throws -> LoadedCapture {
        let reader = try ZipArchiveReader(url: zipURL)
        guard reader.contains("manifest.json") else { throw CaptureBundleLoaderError.missingManifest }
        let manifest = try DateCoding.decodeJSON(CaptureManifest.self, from: try reader.data(for: "manifest.json"))

        let fm = FileManager.default
        let directory = fm.temporaryDirectory
            .appendingPathComponent("FieldCamView", isDirectory: true)
            .appendingPathComponent(manifest.id.uuidString, isDirectory: true)
        if fm.fileExists(atPath: directory.path) {
            try fm.removeItem(at: directory)
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = try reader.extractAll(to: directory)

        let mediaURL = directory.appendingPathComponent(manifest.media.path)
        guard fm.fileExists(atPath: mediaURL.path) else {
            throw CaptureBundleLoaderError.missingMedia(manifest.media.path)
        }

        func sidecarCanLoad(_ path: String, sampleCount: Int) -> Bool {
            guard sampleCount <= maximumLoadedSamples else { return false }
            let url = directory.appendingPathComponent(path)
            guard let attributes = try? fm.attributesOfItem(atPath: url.path),
                  let bytes = (attributes[.size] as? NSNumber)?.intValue else { return false }
            return bytes <= maximumLoadedSidecarBytes
        }

        var locationSamples: [LocationSample] = []
        var locationDataOmitted = false
        if reader.contains("data/location.json") {
            let count = manifest.summary.location?.sampleCount ?? 0
            if sidecarCanLoad("data/location.json", sampleCount: count) {
                locationSamples = try DateCoding.decodeJSON(LocationDataDocument.self, from: try reader.data(for: "data/location.json")).samples
            } else {
                locationDataOmitted = true
            }
        }

        var headingSamples: [HeadingSample] = []
        var orientationSamples: [OrientationSample] = []
        var orientationDataOmitted = false
        if reader.contains("data/orientation.json") {
            let summary = manifest.summary.orientation
            let count = (summary?.headingSampleCount ?? 0) + (summary?.orientationSampleCount ?? 0)
            if sidecarCanLoad("data/orientation.json", sampleCount: count) {
                let document = try DateCoding.decodeJSON(OrientationDataDocument.self, from: try reader.data(for: "data/orientation.json"))
                headingSamples = document.headingSamples
                orientationSamples = document.orientationSamples
            } else {
                orientationDataOmitted = true
            }
        }

        var sensorSamples: [SensorSample] = []
        var sensorDataOmitted = false
        if reader.contains("data/sensors.json") {
            let count = manifest.summary.sensors?.sampleCount ?? 0
            if sidecarCanLoad("data/sensors.json", sampleCount: count) {
                sensorSamples = try DateCoding.decodeJSON(SensorDataDocument.self, from: try reader.data(for: "data/sensors.json")).samples
            } else {
                sensorDataOmitted = true
            }
        }

        let reconstructedAltitude: ReconstructedAltitudeDocument?
        if reader.contains(CaptureAnalysisArchive.reconstructedAltitudeJSONPath) {
            reconstructedAltitude = try DateCoding.decodeJSON(
                ReconstructedAltitudeDocument.self,
                from: try reader.data(for: CaptureAnalysisArchive.reconstructedAltitudeJSONPath)
            )
        } else {
            reconstructedAltitude = nil
        }

        let depthRecording: DepthRecordingIndexDocument?
        if reader.contains(DepthRecordingInput.indexPath) {
            depthRecording = try DateCoding.decodeJSON(
                DepthRecordingIndexDocument.self,
                from: try reader.data(for: DepthRecordingInput.indexPath)
            )
        } else {
            depthRecording = nil
        }

        let reconstructedVelocity: ReconstructedVelocityDocument?
        if reader.contains(CaptureAnalysisArchive.reconstructedVelocityJSONPath) {
            reconstructedVelocity = try DateCoding.decodeJSON(
                ReconstructedVelocityDocument.self,
                from: try reader.data(for: CaptureAnalysisArchive.reconstructedVelocityJSONPath)
            )
        } else {
            reconstructedVelocity = nil
        }

        return LoadedCapture(
            manifest: manifest,
            extractionDirectory: directory,
            mediaURL: mediaURL,
            locationSamples: locationSamples,
            headingSamples: headingSamples,
            orientationSamples: orientationSamples,
            sensorSamples: sensorSamples,
            zipURL: zipURL,
            locationDataOmitted: locationDataOmitted,
            orientationDataOmitted: orientationDataOmitted,
            sensorDataOmitted: sensorDataOmitted,
            reconstructedAltitude: reconstructedAltitude,
            depthRecording: depthRecording,
            reconstructedVelocity: reconstructedVelocity
        )
    }
}
