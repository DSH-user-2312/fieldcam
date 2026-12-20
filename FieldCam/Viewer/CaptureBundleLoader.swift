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
}

enum CaptureBundleLoader {
    /// Opens a capture ZIP, verifies CRC-32/sizes via ZipArchiveReader, extracts it to a temp folder and decodes all data files.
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

        var locationSamples: [LocationSample] = []
        if reader.contains("data/location.json") {
            locationSamples = try DateCoding.decodeJSON(LocationDataDocument.self, from: try reader.data(for: "data/location.json")).samples
        }

        var headingSamples: [HeadingSample] = []
        var orientationSamples: [OrientationSample] = []
        if reader.contains("data/orientation.json") {
            let document = try DateCoding.decodeJSON(OrientationDataDocument.self, from: try reader.data(for: "data/orientation.json"))
            headingSamples = document.headingSamples
            orientationSamples = document.orientationSamples
        }

        var sensorSamples: [SensorSample] = []
        if reader.contains("data/sensors.json") {
            sensorSamples = try DateCoding.decodeJSON(SensorDataDocument.self, from: try reader.data(for: "data/sensors.json")).samples
        }

        return LoadedCapture(
            manifest: manifest,
            extractionDirectory: directory,
            mediaURL: mediaURL,
            locationSamples: locationSamples,
            headingSamples: headingSamples,
            orientationSamples: orientationSamples,
            sensorSamples: sensorSamples,
            zipURL: zipURL
        )
    }
}
