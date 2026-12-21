import Foundation

public enum CaptureBuilderError: Error, LocalizedError {
    case emptyMedia
    case invalidMediaFileName(String)
    case missingDeviceInfo

    public var errorDescription: String? {
        switch self {
        case .emptyMedia: return "The capture has no media data."
        case .invalidMediaFileName(let name): return "Invalid media file name: \(name)"
        case .missingDeviceInfo: return "Device information is missing."
        }
    }
}

/// Assembles the complete capture bundle (media + sidecar data + manifest + README) into one ZIP archive.
public enum CaptureBuilder {
    public static let schemaVersion = 1
    public static let generatorName = "FieldCam 1.0"

    public static func build(draft: CaptureDraft, zipURL: URL, exportedAt: Date = Date()) throws -> CaptureBuildResult {
        guard !draft.mediaData.isEmpty else { throw CaptureBuilderError.emptyMedia }
        let date = draft.createdAt
        let mediaName = try sanitizedMediaName(draft.mediaFileName, kind: draft.kind)
        let mediaPath = "media/\(mediaName)"

        var options = draft.options
        options.videoEnabled = (draft.kind == .video)
        let kind = draft.kind
        let lowerBound = draft.window.start.addingTimeInterval(-0.001)
        let upperBound = draft.window.end.addingTimeInterval(0.001)

        // Toggle gating and window clamping happen here so disabled or out-of-window data can never leak into an archive.
        let locations = options.recordLocation
            ? draft.samples.locations.filter { $0.timestamp >= lowerBound && $0.timestamp <= upperBound }.sorted { $0.timestamp < $1.timestamp }
            : []
        let headings = options.recordOrientation
            ? draft.samples.headings.filter { $0.timestamp >= lowerBound && $0.timestamp <= upperBound }.sorted { $0.timestamp < $1.timestamp }
            : []
        let orientations = options.recordOrientation
            ? draft.samples.orientations.filter { $0.timestamp >= lowerBound && $0.timestamp <= upperBound }.sorted { $0.timestamp < $1.timestamp }
            : []
        let sensors = options.recordSensors
            ? draft.samples.sensors.filter { $0.timestamp >= lowerBound && $0.timestamp <= upperBound }.sorted { $0.timestamp < $1.timestamp }
            : []

        let summary = CaptureSummaryBuilder.summary(locations: locations, headings: headings, orientations: orientations, sensors: sensors)

        // Entry list: every member is hashed and then written into the archive.
        struct Entry {
            var path: String
            var role: String
            var contentType: String
            var data: Data
            var recordCount: Int?
            var compression: ZipCompression
        }

        let metadata = CaptureMetadata(
            schemaVersion: schemaVersion,
            app: CaptureMetadataApp(
                name: draft.device.appName,
                id: draft.device.appId,
                version: draft.device.appVersion,
                build: draft.device.appBuild
            ),
            zip: CaptureMetadataZip(
                id: draft.id,
                fileName: zipURL.lastPathComponent,
                capturedAt: date,
                exportedAt: exportedAt
            )
        )
        let metadataData = try DateCoding.encodeJSON(metadata, prettyPrinted: true)
        var entries: [Entry] = [
            Entry(path: "metadata.json", role: "metadata", contentType: "application/json", data: metadataData, recordCount: nil, compression: .automatic)
        ]
        entries.append(Entry(
            path: mediaPath, role: "media", contentType: draft.mediaContentType, data: draft.mediaData,
            recordCount: nil, compression: .store
        ))

        if let thumbnail = draft.thumbnailJPEG, !thumbnail.isEmpty {
            entries.append(Entry(path: "thumbnail.jpg", role: "thumbnail", contentType: "image/jpeg", data: thumbnail, recordCount: nil, compression: .store))
        }

        if !locations.isEmpty {
            let doc = LocationDataDocument(captureId: draft.id, samples: locations)
            entries.append(Entry(path: "data/location.json", role: "location-json", contentType: "application/json", data: try DateCoding.encodeJSON(doc, prettyPrinted: true), recordCount: locations.count, compression: .automatic))
            entries.append(Entry(path: "data/location.csv", role: "location-csv", contentType: "text/csv", data: CaptureCSV.locationCSV(locations), recordCount: locations.count, compression: .automatic))
            entries.append(Entry(path: "data/location.geojson", role: "location-geojson", contentType: "application/geo+json", data: try LocationGeoJSON.data(captureId: draft.id, samples: locations), recordCount: locations.count, compression: .automatic))
        }

        if options.recordOrientation && (!headings.isEmpty || !orientations.isEmpty) {
            let doc = OrientationDataDocument(captureId: draft.id, headingSamples: headings, orientationSamples: orientations)
            entries.append(Entry(path: "data/orientation.json", role: "orientation-json", contentType: "application/json", data: try DateCoding.encodeJSON(doc, prettyPrinted: true), recordCount: headings.count + orientations.count, compression: .automatic))
            entries.append(Entry(path: "data/orientation.csv", role: "orientation-csv", contentType: "text/csv", data: CaptureCSV.orientationCSV(orientations), recordCount: orientations.count, compression: .automatic))
            if !headings.isEmpty {
                entries.append(Entry(path: "data/heading.csv", role: "heading-csv", contentType: "text/csv", data: CaptureCSV.headingCSV(headings), recordCount: headings.count, compression: .automatic))
            }
        }

        if !sensors.isEmpty {
            let sensorDoc = SensorDataDocument(captureId: draft.id, samples: sensors)
            entries.append(Entry(path: "data/sensors.json", role: "sensors-json", contentType: "application/json", data: try DateCoding.encodeJSON(sensorDoc, prettyPrinted: false), recordCount: sensors.count, compression: .automatic))
            entries.append(Entry(path: "data/sensors.csv", role: "sensors-csv", contentType: "text/csv", data: CaptureCSV.sensorCSV(sensors, captureStart: draft.window.start), recordCount: sensors.count, compression: .automatic))
            if let sensorSummary = summary.sensors {
                let doc = SensorSummaryDocument(captureId: draft.id, summary: sensorSummary)
                entries.append(Entry(path: "data/sensors_summary.json", role: "sensors-summary", contentType: "application/json", data: try DateCoding.encodeJSON(doc, prettyPrinted: true), recordCount: sensors.count, compression: .automatic))
            }
        }

        let fileInfos = entries.map { entry in
            CaptureFile(
                path: entry.path,
                role: entry.role,
                contentType: entry.contentType,
                byteSize: entry.data.count,
                sha256: SHA256.hexDigest(entry.data),
                recordCount: entry.recordCount
            )
        }

        let title = (draft.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? draft.title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : CaptureNaming.defaultTitle(kind: kind, date: date, timeZone: .current)

        let mediaInfo = MediaInfo(
            path: mediaPath,
            contentType: draft.mediaContentType,
            byteSize: draft.mediaData.count,
            sha256: SHA256.hexDigest(draft.mediaData),
            durationSeconds: draft.mediaDurationSeconds,
            pixelWidth: draft.mediaPixelWidth,
            pixelHeight: draft.mediaPixelHeight
        )

        let thumbnailFileInfo = fileInfos.first { $0.role == "thumbnail" }
        let manifest = CaptureManifest(
            schemaVersion: schemaVersion,
            generator: generatorName,
            id: draft.id,
            title: title,
            createdAt: date,
            kind: kind,
            source: draft.source,
            options: options,
            window: draft.window,
            device: draft.device,
            camera: draft.camera,
            simulation: draft.simulation,
            notes: draft.notes,
            media: mediaInfo,
            thumbnail: thumbnailFileInfo,
            files: fileInfos,
            summary: summary
        )

        let readme = makeReadme(manifest: manifest, counts: CaptureSampleCounts(locations: locations.count, headings: headings.count, orientations: orientations.count, sensors: sensors.count))
        let manifestData = try DateCoding.encodeJSON(manifest, prettyPrinted: true)

        let writer = try ZipArchiveWriter(outputURL: zipURL)
        try writer.addEntry(path: "README.txt", data: readme, modificationDate: date, compression: .automatic)
        try writer.addEntry(path: "manifest.json", data: manifestData, modificationDate: date, compression: .automatic)
        for entry in entries {
            try writer.addEntry(path: entry.path, data: entry.data, modificationDate: date, compression: entry.compression)
        }
        let archive = try writer.finish()

        let locationSummary = summary.location
        let record = CaptureRecord(
            id: draft.id,
            title: title,
            createdAt: date,
            kind: kind,
            source: draft.source,
            durationSeconds: draft.mediaDurationSeconds ?? draft.window.durationSeconds,
            sampleCounts: CaptureSampleCounts(
                locations: locations.count,
                headings: headings.count,
                orientations: orientations.count,
                sensors: sensors.count
            ),
            zipFileName: zipURL.lastPathComponent,
            zipByteSize: Int64(archive.archiveBytes),
            mediaPath: mediaPath,
            mediaContentType: draft.mediaContentType,
            mediaSHA256: mediaInfo.sha256,
            thumbnailFileName: thumbnailFileInfo != nil ? "\(draft.id.uuidString).jpg" : nil,
            hasLocation: !locations.isEmpty,
            hasOrientation: !headings.isEmpty || !orientations.isEmpty,
            hasSensors: !sensors.isEmpty,
            startLatitude: locationSummary?.start.latitude,
            startLongitude: locationSummary?.start.longitude,
            endLatitude: locationSummary?.end.latitude,
            endLongitude: locationSummary?.end.longitude,
            simulationScenario: draft.simulation?.scenario,
            simulationSeed: draft.simulation?.seed,
            notes: draft.notes
        )

        return CaptureBuildResult(manifest: manifest, record: record, archive: archive)
    }

    private static func sanitizedMediaName(_ raw: String, kind: CaptureKind) throws -> String {
        let fallback = kind == .photo ? "photo.jpg" : "video.mp4"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.isEmpty ? fallback : trimmed
        // The media file name must be one plain path component. Do not quietly strip
        // directories from a caller-supplied value such as "../escape.jpg".
        guard !candidate.isEmpty, candidate != ".", candidate != "..", !candidate.contains("/"), !candidate.contains("\\"), !candidate.contains("\0") else {
            throw CaptureBuilderError.invalidMediaFileName(raw)
        }
        return candidate
    }

    private static func makeReadme(manifest: CaptureManifest, counts: CaptureSampleCounts) -> Data {
        var lines: [String] = []
        lines.append("FieldCam capture bundle")
        lines.append("=======================")
        lines.append("")
        lines.append("Title:        \(manifest.title)")
        lines.append("Capture ID:   \(manifest.id.uuidString)")
        lines.append("Created (UTC): \(DateCoding.iso8601String(from: manifest.createdAt))")
        lines.append("Media:        \(manifest.kind == .photo ? "Photo" : "Video") (\(manifest.media.contentType), \(manifest.media.byteSize) bytes)")
        lines.append("Source:       \(manifest.source == .simulated ? "SIMULATED (synthetic camera and sensors)" : "Device hardware")")
        if let camera = manifest.camera {
            lines.append("Camera:       \(camera.position) \(camera.lens), zoom \(NumberText.fixed(camera.zoomFactor, decimals: 2))x, flash \(camera.flashMode)")
        }
        let device = manifest.device
        lines.append("App:          \(device.appName) (\(device.appId)) version \(device.appVersion) (\(device.appBuild))")
        lines.append("Device:       \(device.model) - \(device.systemName) \(device.systemVersion)")
        lines.append("Window (UTC): \(DateCoding.iso8601String(from: manifest.window.start)) .. \(DateCoding.iso8601String(from: manifest.window.end)) (\(NumberText.fixed(manifest.window.durationSeconds, decimals: 3)) s)")
        lines.append("")
        lines.append("Recorded data")
        lines.append("-------------")
        lines.append("GPS / location:            \(manifest.options.recordLocation ? "ON" : "OFF") - \(counts.locations) samples")
        lines.append("Orientation / bearing:     \(manifest.options.recordOrientation ? "ON" : "OFF") - \(counts.headings) headings, \(counts.orientations) orientation samples")
        lines.append("Motion sensors/barometer:  \(manifest.options.recordSensors ? "ON" : "OFF") - \(counts.sensors) samples")
        lines.append("Video:                     \(manifest.kind == .video ? "ON" : "OFF")")
        if let sim = manifest.simulation {
            lines.append("")
            lines.append("SIMULATION: scenario=\(sim.scenario.rawValue), seed=\(sim.seed), rate=\(NumberText.fixed(sim.sampleRateHz, decimals: 1)) Hz, noiseScale=\(NumberText.fixed(sim.noiseScale, decimals: 2)), generator=\(sim.generatorVersion).")
            lines.append("All timestamps are derived from the simulated session clock; values are synthetic and must not be used as real measurements.")
        }
        lines.append("")
        lines.append("Files")
        lines.append("-----")
        lines.append("README.txt                 This file")
        lines.append("metadata.json              App identity (name, id, version/build) and ZIP id/file name/exported time")
        lines.append("manifest.json              Full metadata, file hashes, options, window, device and data summaries")
        lines.append("\(manifest.media.path.padding(toLength: max(27, manifest.media.path.count + 1), withPad: " ", startingAt: 0))Primary media (\(manifest.media.contentType))")
        if manifest.thumbnail != nil {
            lines.append("thumbnail.jpg              Library thumbnail, also used to preview the archive")
        }
        lines.append("data/location.json         GPS samples as JSON (when location is ON)")
        lines.append("data/location.csv          GPS samples as CSV (when location is ON)")
        lines.append("data/location.geojson      Track line + per-sample points for GIS/map tools (when location is ON)")
        lines.append("data/orientation.json      Heading and orientation samples as JSON (when orientation is ON)")
        lines.append("data/orientation.csv       Orientation samples as CSV (when orientation is ON)")
        lines.append("data/heading.csv           CoreLocation-style heading samples (when headings exist)")
        lines.append("data/sensors.json          Motion + barometer samples as JSON (when sensors are ON)")
        lines.append("data/sensors.csv           Unified motion + barometer time series (when sensors are ON)")
        lines.append("data/sensors_summary.json  Channel statistics for sensors.csv (when sensors are ON)")
        lines.append("")
        lines.append("Units and conventions")
        lines.append("---------------------")
        lines.append("- All timestamps are UTC ISO-8601 with milliseconds; *_unix columns are seconds since 1970-01-01T00:00:00Z.")
        lines.append("- latitude/longitude: WGS-84 degrees; altitude: meters above sea level.")
        lines.append("- speed: m/s; course and headings: degrees clockwise from true north (magnetic heading noted separately).")
        lines.append("- roll/pitch/yaw/attitude: degrees; yaw normalized to 0..<360.")
        lines.append("- user acceleration: g (1 g = 9.80665 m/s^2), gravity removed; gravity: g.")
        lines.append("- rotation rate (gyro): rad/s. magnetic field: microtesla (uT). pressure: hPa (millibars). relative altitude: meters.")
        lines.append("- CSV files are UTF-8, comma-separated, one header row, POSIX decimal points.")
        lines.append("- File integrity: manifest.json lists SHA-256 and byte size for every payload file (metadata, media, thumbnail and data); manifest.json itself is not listed.")
        lines.append("")
        return Data(lines.joined(separator: "\n").utf8)
    }
}
