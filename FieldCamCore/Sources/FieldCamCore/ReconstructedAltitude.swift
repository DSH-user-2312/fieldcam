import Foundation

// MARK: - Reconstructed altitude (derived post-capture dataset)

public enum AltitudeFusionQuality: String, Codable, CaseIterable, Sendable {
    case good
    case fair
    case low

    public var displayName: String {
        switch self {
        case .good: return "Good"
        case .fair: return "Fair"
        case .low: return "Low"
        }
    }
}

/// One reconstructed altitude sample. This is a derived value, not a replacement for any original
/// GPS altitude, pressure, or relative-altitude row.
public struct ReconstructedAltitudeSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var fusedAltitudeMeters: Double
    public var gpsReferenceAltitudeMeters: Double
    public var gpsReferenceVerticalAccuracyMeters: Double
    public var gpsReferenceTimeDeltaSeconds: Double
    public var barometricRelativeAltitudeMeters: Double
    public var pressureHectopascals: Double?
    public var confidence: Double
    public var quality: AltitudeFusionQuality
}

public struct ReconstructedAltitudeSummary: Codable, Equatable, Sendable {
    public var sampleCount: Int
    public var durationSeconds: Double
    public var startTime: Date
    public var endTime: Date
    public var gpsFixCount: Int
    public var barometerSampleCount: Int
    public var matchedGPSAnchorCount: Int
    public var offsetMeters: Double
    public var offsetUncertaintyMeters: Double
    public var residualStdDevMeters: Double
    public var medianGpsVerticalAccuracyMeters: Double
    public var startFusedAltitudeMeters: Double
    public var endFusedAltitudeMeters: Double
    public var minFusedAltitudeMeters: Double
    public var maxFusedAltitudeMeters: Double
    public var meanConfidence: Double
    public var minimumConfidence: Double
    public var maximumConfidence: Double
    public var quality: AltitudeFusionQuality
    public var warnings: [String]
}

public struct ReconstructedAltitudeDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var captureId: UUID
    public var generatedAt: Date
    public var algorithm: String
    public var algorithmVersion: String
    public var dataSources: [String]
    public var count: Int
    public var summary: ReconstructedAltitudeSummary
    public var samples: [ReconstructedAltitudeSample]
}

/// A compact index for the capture-level `data/spatial_analysis_summary.json` file. The list is
/// intentionally extensible so later phases can append other derived analyses.
public struct SpatialAnalysisSummaryDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var captureId: UUID
    public var generatedAt: Date
    public var analyses: [SpatialAnalysisEntry]
}

public struct SpatialAnalysisEntry: Codable, Equatable, Sendable {
    public var kind: String
    public var algorithm: String
    public var algorithmVersion: String
    public var status: String
    public var dataSources: [String]
    public var sampleCount: Int
    public var startTime: Date
    public var endTime: Date
    public var quality: AltitudeFusionQuality
    public var meanConfidence: Double
    public var warnings: [String]
    public var derivedFiles: [String]
}

public enum AltitudeFusionError: Error, LocalizedError {
    case noValidGPSAltitude
    case noBarometricAltitude
    case noOverlappingBarometerAndGPS

    public var errorDescription: String? {
        switch self {
        case .noValidGPSAltitude:
            return "No valid GPS altitude samples with a usable vertical accuracy are available in this capture."
        case .noBarometricAltitude:
            return "No barometric relative altitude or pressure samples are available in this capture."
        case .noOverlappingBarometerAndGPS:
            return "GPS altitude and barometer samples do not overlap closely enough in time to anchor a reconstruction."
        }
    }
}

/// Offline, GPS-anchored barometric offset fusion.
///
/// The barometer supplies high-rate relative-altitude change. A single weighted offset is fitted to
/// the GPS fixes (weighted by the inverse of their vertical-accuracy variance), then added to each
/// barometric relative sample. Original samples are never modified.
public enum AltitudeFusion {
    public static let algorithm = "gps_anchored_barometric_offset"
    public static let algorithmName = "GPS-anchored barometric offset fusion"
    public static let algorithmVersion = "1.0"
    public static let dataSources = [
        "location.altitude",
        "location.verticalAccuracy",
        "sensors.relativeAltitudeMeters",
        "sensors.pressureHectopascals"
    ]
    public static let maximumInterpolationGapSeconds: TimeInterval = 3.0
    public static let confidenceHalfLifeSeconds: Double = 45.0

    private struct BarometricPoint {
        let timestamp: Date
        let relativeAltitude: Double
        let pressureHectopascals: Double?
    }

    private struct AnchorPoint {
        let location: LocationSample
        let relativeAltitude: Double
        let residual: Double
        let weight: Double
        var timestamp: Date { location.timestamp }
    }

    public static func analyze(
        captureId: UUID,
        locations: [LocationSample],
        sensors: [SensorSample],
        generatedAt: Date = Date()
    ) throws -> ReconstructedAltitudeDocument {
        let validLocations = locations.filter { location in
            location.altitude.isFinite && location.verticalAccuracy.isFinite && location.verticalAccuracy >= 0
        }.sorted { $0.timestamp < $1.timestamp }
        guard !validLocations.isEmpty else { throw AltitudeFusionError.noValidGPSAltitude }

        let barometer = barometricPoints(from: sensors)
        guard !barometer.isEmpty else { throw AltitudeFusionError.noBarometricAltitude }

        var anchors: [AnchorPoint] = []
        anchors.reserveCapacity(validLocations.count)
        for location in validLocations {
            guard let relative = interpolatedRelativeAltitude(at: location.timestamp, in: barometer) else { continue }
            let accuracy = max(location.verticalAccuracy, 0.5)
            let variance = accuracy * accuracy + 0.25
            let residual = location.altitude - relative
            anchors.append(AnchorPoint(location: location, relativeAltitude: relative, residual: residual, weight: 1.0 / variance))
        }
        guard !anchors.isEmpty else { throw AltitudeFusionError.noOverlappingBarometerAndGPS }

        let weightSum = anchors.reduce(0.0) { $0 + $1.weight }
        guard weightSum.isFinite, weightSum > 0 else { throw AltitudeFusionError.noOverlappingBarometerAndGPS }
        let offset = anchors.reduce(0.0) { $0 + $1.residual * $1.weight } / weightSum
        let varianceEstimate = anchors.reduce(0.0) { $0 + $1.weight * pow($1.residual - offset, 2) } / weightSum
        let residualStdDev = sqrt(max(0, varianceEstimate))
        let offsetUncertainty = sqrt(max(1.0 / weightSum, varianceEstimate / Double(anchors.count)))
        let medianAccuracy = median(anchors.map { $0.location.verticalAccuracy })
        let anchorScore = min(1.0, Double(anchors.count) / 3.0)
        let accuracyScore = 1.0 / (1.0 + medianAccuracy / 10.0)
        // A good reported GPS accuracy is not enough if the fixes disagree with the barometric
        // series. Once residuals exceed the expected scale, confidence falls away sharply.
        let residualRatio = residualStdDev / max(medianAccuracy, 1.0)
        let consistencyScore = 1.0 / (1.0 + max(0.0, residualRatio - 1.0))
        let baseConfidence = accuracyScore * consistencyScore * (0.35 + 0.65 * anchorScore)

        var samples: [ReconstructedAltitudeSample] = []
        samples.reserveCapacity(barometer.count)
        var confidenceSum = 0.0
        var minimumConfidence = Double.greatestFiniteMagnitude
        var maximumConfidence = 0.0
        var farFromAnchor = 0

        for point in barometer {
            let near = nearestAnchor(to: point.timestamp, in: anchors)
            let gap = abs(point.timestamp.timeIntervalSince(near.timestamp))
            let timeScore = pow(0.5, gap / confidenceHalfLifeSeconds)
            let confidence = min(1.0, max(0.0, baseConfidence * timeScore))
            if gap > confidenceHalfLifeSeconds { farFromAnchor += 1 }
            confidenceSum += confidence
            minimumConfidence = min(minimumConfidence, confidence)
            maximumConfidence = max(maximumConfidence, confidence)
            samples.append(ReconstructedAltitudeSample(
                timestamp: point.timestamp,
                fusedAltitudeMeters: offset + point.relativeAltitude,
                gpsReferenceAltitudeMeters: near.location.altitude,
                gpsReferenceVerticalAccuracyMeters: near.location.verticalAccuracy,
                gpsReferenceTimeDeltaSeconds: point.timestamp.timeIntervalSince(near.timestamp),
                barometricRelativeAltitudeMeters: point.relativeAltitude,
                pressureHectopascals: point.pressureHectopascals,
                confidence: confidence,
                quality: quality(for: confidence)
            ))
        }

        guard let firstSample = samples.first, let lastSample = samples.last else {
            throw AltitudeFusionError.noBarometricAltitude
        }
        let meanConfidence = confidenceSum / Double(samples.count)
        let fused = samples.map { $0.fusedAltitudeMeters }
        var warnings: [String] = []
        if anchors.count == 1 {
            warnings.append("Only one GPS fix anchors the barometric series; confidence is low.")
        }
        let unmatched = validLocations.count - anchors.count
        if unmatched > 0 {
            warnings.append("\(unmatched) GPS fix(es) could not be matched to barometer samples within the interpolation gap.")
        }
        if medianAccuracy > 10 {
            warnings.append(String(format: "Median GPS vertical accuracy is ±%.1f m; interpret the reconstruction with caution.", medianAccuracy))
        }
        if !anchors.isEmpty && farFromAnchor * 4 > samples.count {
            warnings.append("More than a quarter of barometer samples are over 45 seconds from a matched GPS anchor.")
        }
        if residualStdDev > max(3.0, medianAccuracy * 1.5) {
            warnings.append(String(format: "GPS anchors disagree with the barometric series (residual standard deviation ±%.2f m vs median vertical accuracy ±%.1f m); confidence is downgraded.", residualStdDev, medianAccuracy))
        }

        let summary = ReconstructedAltitudeSummary(
            sampleCount: samples.count,
            durationSeconds: max(0, lastSample.timestamp.timeIntervalSince(firstSample.timestamp)),
            startTime: firstSample.timestamp,
            endTime: lastSample.timestamp,
            gpsFixCount: validLocations.count,
            barometerSampleCount: barometer.count,
            matchedGPSAnchorCount: anchors.count,
            offsetMeters: offset,
            offsetUncertaintyMeters: offsetUncertainty,
            residualStdDevMeters: residualStdDev,
            medianGpsVerticalAccuracyMeters: medianAccuracy,
            startFusedAltitudeMeters: firstSample.fusedAltitudeMeters,
            endFusedAltitudeMeters: lastSample.fusedAltitudeMeters,
            minFusedAltitudeMeters: fused.min() ?? firstSample.fusedAltitudeMeters,
            maxFusedAltitudeMeters: fused.max() ?? firstSample.fusedAltitudeMeters,
            meanConfidence: meanConfidence,
            minimumConfidence: minimumConfidence,
            maximumConfidence: maximumConfidence,
            quality: quality(for: meanConfidence),
            warnings: warnings
        )
        return ReconstructedAltitudeDocument(
            schemaVersion: 1,
            captureId: captureId,
            generatedAt: generatedAt,
            algorithm: algorithm,
            algorithmVersion: algorithmVersion,
            dataSources: dataSources,
            count: samples.count,
            summary: summary,
            samples: samples
        )
    }

    public static func quality(for confidence: Double) -> AltitudeFusionQuality {
        if confidence >= 0.65 { return .good }
        if confidence >= 0.30 { return .fair }
        return .low
    }

    private static func barometricPoints(from sensors: [SensorSample]) -> [BarometricPoint] {
        let ordered = sensors.sorted { $0.timestamp < $1.timestamp }
        func upsert(_ point: BarometricPoint, into points: inout [BarometricPoint]) {
            if let last = points.last, last.timestamp == point.timestamp {
                points[points.count - 1] = point
            } else {
                points.append(point)
            }
        }

        var relativePoints: [BarometricPoint] = []
        for sensor in ordered {
            guard let relative = sensor.relativeAltitudeMeters, relative.isFinite else { continue }
            let pressure = sensor.pressureHectopascals.flatMap { $0.isFinite ? $0 : nil }
            upsert(BarometricPoint(timestamp: sensor.timestamp, relativeAltitude: relative, pressureHectopascals: pressure), into: &relativePoints)
        }
        if !relativePoints.isEmpty { return relativePoints }

        // Some arbitrary sources expose only pressure. Convert it to a relative standard-atmosphere
        // altitude change; the absolute bias is absorbed by the GPS anchor.
        var pressurePoints: [BarometricPoint] = []
        var referencePressure: Double?
        for sensor in ordered {
            guard let pressure = sensor.pressureHectopascals, pressure.isFinite, pressure > 0 else { continue }
            let reference = referencePressure ?? pressure
            referencePressure = reference
            let relative = pressureAltitude(pressure) - pressureAltitude(reference)
            upsert(BarometricPoint(timestamp: sensor.timestamp, relativeAltitude: relative, pressureHectopascals: pressure), into: &pressurePoints)
        }
        return pressurePoints
    }

    private static func pressureAltitude(_ pressureHectopascals: Double) -> Double {
        44330.0 * (1.0 - pow(pressureHectopascals / 1013.25, 0.190295))
    }

    private static func interpolatedRelativeAltitude(at timestamp: Date, in points: [BarometricPoint]) -> Double? {
        let target = timestamp.timeIntervalSince1970
        var low = 0
        var high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].timestamp.timeIntervalSince1970 < target {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if low < points.count, abs(points[low].timestamp.timeIntervalSince1970 - target) < 0.0005 {
            return points[low].relativeAltitude
        }
        guard low > 0, low < points.count else { return nil }
        let before = points[low - 1]
        let after = points[low]
        let gap = after.timestamp.timeIntervalSince(before.timestamp)
        guard gap > 0, gap <= maximumInterpolationGapSeconds else { return nil }
        let fraction = (target - before.timestamp.timeIntervalSince1970) / gap
        return before.relativeAltitude + (after.relativeAltitude - before.relativeAltitude) * fraction
    }

    private static func nearestAnchor(to timestamp: Date, in anchors: [AnchorPoint]) -> AnchorPoint {
        let target = timestamp.timeIntervalSince1970
        var low = 0
        var high = anchors.count
        while low < high {
            let middle = (low + high) / 2
            if anchors[middle].timestamp.timeIntervalSince1970 < target {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if low == 0 { return anchors[0] }
        if low == anchors.count { return anchors[anchors.count - 1] }
        let before = anchors[low - 1]
        let after = anchors[low]
        return abs(before.timestamp.timeIntervalSince1970 - target) <= abs(after.timestamp.timeIntervalSince1970 - target) ? before : after
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle]) / 2.0
    }
}

// MARK: - Derived CSV

public extension CaptureCSV {
    static let reconstructedAltitudeHeader = "timestamp_iso,timestamp_unix,elapsed_s,fused_altitude_m,gps_reference_altitude_m,gps_reference_vertical_accuracy_m,gps_reference_time_delta_s,barometric_relative_altitude_m,pressure_hPa,confidence,quality"

    static func reconstructedAltitudeRow(_ sample: ReconstructedAltitudeSample, captureStart: Date) -> String {
        [
            DateCoding.iso8601String(from: sample.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(sample.timestamp), decimals: 3),
            NumberText.fixed(sample.timestamp.timeIntervalSince(captureStart), decimals: 3),
            NumberText.fixed(sample.fusedAltitudeMeters, decimals: 3),
            NumberText.fixed(sample.gpsReferenceAltitudeMeters, decimals: 3),
            NumberText.fixed(sample.gpsReferenceVerticalAccuracyMeters, decimals: 2),
            NumberText.fixed(sample.gpsReferenceTimeDeltaSeconds, decimals: 3),
            NumberText.fixed(sample.barometricRelativeAltitudeMeters, decimals: 3),
            NumberText.optional(sample.pressureHectopascals, decimals: 3),
            NumberText.fixed(sample.confidence, decimals: 4),
            sample.quality.rawValue
        ].joined(separator: ",")
    }

    static func reconstructedAltitudeCSV(_ samples: [ReconstructedAltitudeSample], captureStart: Date) -> Data {
        var lines = [reconstructedAltitudeHeader]
        lines.reserveCapacity(samples.count + 1)
        for sample in samples { lines.append(reconstructedAltitudeRow(sample, captureStart: captureStart)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}

// MARK: - Derived archive installation

public struct CaptureAnalysisInstallResult: Equatable, Sendable {
    public let manifest: CaptureManifest
    public let archiveByteSize: Int64
}

public enum CaptureAnalysisArchiveError: Error, LocalizedError {
    case missingManifest
    case captureIdentifierMismatch
    case missingExtractedFile(String)
    case originalMemberIntegrityMismatch(String)
    case archiveSizeMismatch

    public var errorDescription: String? {
        switch self {
        case .missingManifest:
            return "This archive has no manifest.json and cannot receive derived analysis files."
        case .captureIdentifierMismatch:
            return "The analysis document belongs to a different capture and was not written."
        case .missingExtractedFile(let path):
            return "The original archive member could not be read for rewriting: \(path)."
        case .originalMemberIntegrityMismatch(let path):
            return "An original archive member no longer matches its manifest SHA-256/size: \(path). The capture was not rewritten."
        case .archiveSizeMismatch:
            return "The rewritten capture archive size did not match its ZIP summary."
        }
    }
}

public enum CaptureAnalysisArchive {
    public static let reconstructedAltitudeJSONPath = "data/reconstructed_altitude.json"
    public static let reconstructedAltitudeCSVPath = "data/reconstructed_altitude.csv"
    public static let spatialAnalysisSummaryPath = "data/spatial_analysis_summary.json"

    public static let reconstructedAltitudeRoles: Set<String> = [
        "reconstructed-altitude-json",
        "reconstructed-altitude-csv",
        "spatial-analysis-summary"
    ]
    public static let reconstructedAltitudePaths: Set<String> = [
        reconstructedAltitudeJSONPath,
        reconstructedAltitudeCSVPath,
        spatialAnalysisSummaryPath
    ]

    public static func hasReconstructedAltitude(_ manifest: CaptureManifest) -> Bool {
        manifest.files.contains { reconstructedAltitudeRoles.contains($0.role) }
    }

    public static func summaryDocument(for document: ReconstructedAltitudeDocument) -> SpatialAnalysisSummaryDocument {
        SpatialAnalysisSummaryDocument(
            schemaVersion: 1,
            captureId: document.captureId,
            generatedAt: document.generatedAt,
            analyses: [
                SpatialAnalysisEntry(
                    kind: "reconstructed_altitude",
                    algorithm: document.algorithm,
                    algorithmVersion: document.algorithmVersion,
                    status: "complete",
                    dataSources: document.dataSources,
                    sampleCount: document.samples.count,
                    startTime: document.summary.startTime,
                    endTime: document.summary.endTime,
                    quality: document.summary.quality,
                    meanConfidence: document.summary.meanConfidence,
                    warnings: document.summary.warnings,
                    derivedFiles: [
                        reconstructedAltitudeJSONPath,
                        reconstructedAltitudeCSVPath,
                        spatialAnalysisSummaryPath
                    ]
                )
            ]
        )
    }

    /// Adds or replaces the reconstructed-altitude files inside a capture ZIP. Every other ZIP
    /// member is rewritten from its original contents (unchanged), then manifest.files is
    /// extended so the new payload hashes stay verifiable. The replacement is atomic.
    public static func installReconstructedAltitude(
        _ document: ReconstructedAltitudeDocument,
        in zipURL: URL,
        extractedDirectory: URL? = nil,
        modificationDate: Date = Date()
    ) throws -> CaptureAnalysisInstallResult {
        let fm = FileManager.default
        let reader = try ZipArchiveReader(url: zipURL)
        guard reader.contains("manifest.json") else { throw CaptureAnalysisArchiveError.missingManifest }
        let original = try DateCoding.decodeJSON(CaptureManifest.self, from: try reader.data(for: "manifest.json"))
        guard original.id == document.captureId else { throw CaptureAnalysisArchiveError.captureIdentifierMismatch }

        var ownedDirectory: URL?
        let directory: URL
        if let extractedDirectory {
            directory = extractedDirectory
        } else {
            let temporary = fm.temporaryDirectory.appendingPathComponent("fieldcam-analysis-\(UUID().uuidString)", isDirectory: true)
            try reader.extractAll(to: temporary)
            directory = temporary
            ownedDirectory = temporary
        }
        defer { if let ownedDirectory { try? fm.removeItem(at: ownedDirectory) } }

        // The reader verified CRCs, but the extracted files/manifest could have been tampered with
        // after extraction. Verify original payload hashes before replacing anything.
        for file in original.files where !reconstructedAltitudeRoles.contains(file.role) && !reconstructedAltitudePaths.contains(file.path) {
            let source = directory.appendingPathComponent(file.path)
            guard fm.fileExists(atPath: source.path) else { throw CaptureAnalysisArchiveError.missingExtractedFile(file.path) }
            let digest = try FileDigestReader.compute(fileURL: source)
            guard digest.byteSize == file.byteSize, digest.sha256 == file.sha256 else {
                throw CaptureAnalysisArchiveError.originalMemberIntegrityMismatch(file.path)
            }
        }

        let summaryDoc = try mergedSpatialSummary(
            reader: reader, captureId: document.captureId, generatedAt: document.generatedAt,
            replacingKind: "reconstructed_altitude", newEntries: summaryDocument(for: document).analyses
        )
        let jsonData = try DateCoding.encodeJSON(document, prettyPrinted: true)
        let csvData = CaptureCSV.reconstructedAltitudeCSV(document.samples, captureStart: original.window.start)
        let summaryData = try DateCoding.encodeJSON(summaryDoc, prettyPrinted: true)
        let derived: [(path: String, role: String, contentType: String, data: Data)] = [
            (reconstructedAltitudeJSONPath, "reconstructed-altitude-json", "application/json", jsonData),
            (reconstructedAltitudeCSVPath, "reconstructed-altitude-csv", "text/csv", csvData),
            (spatialAnalysisSummaryPath, "spatial-analysis-summary", "application/json", summaryData)
        ]

        var manifest = original
        manifest.files = original.files.filter {
            !reconstructedAltitudeRoles.contains($0.role) && !reconstructedAltitudePaths.contains($0.path)
        }
        for item in derived {
            manifest.files.append(CaptureFile(
                path: item.path,
                role: item.role,
                contentType: item.contentType,
                byteSize: item.data.count,
                sha256: SHA256.hexDigest(item.data),
                recordCount: document.samples.count
            ))
        }
        let manifestData = try DateCoding.encodeJSON(manifest, prettyPrinted: true)

        let outputURL = zipURL.deletingLastPathComponent()
            .appendingPathComponent(".\(zipURL.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).analysis.zip")
        do {
            let writer = try ZipArchiveWriter(outputURL: outputURL)
            var wroteManifest = false
            for entry in reader.entries {
                if entry.path.hasSuffix("/") { continue }
                if reconstructedAltitudePaths.contains(entry.path) { continue }
                let source = directory.appendingPathComponent(entry.path)
                guard fm.fileExists(atPath: source.path) else {
                    throw CaptureAnalysisArchiveError.missingExtractedFile(entry.path)
                }
                if entry.path == "manifest.json" {
                    try writer.addEntry(path: entry.path, data: manifestData, modificationDate: modificationDate)
                    wroteManifest = true
                } else {
                    try writer.addEntry(path: entry.path, fileURL: source, modificationDate: modificationDate)
                }
            }
            guard wroteManifest else { throw CaptureAnalysisArchiveError.missingManifest }
            for item in derived {
                try writer.addEntry(path: item.path, data: item.data, modificationDate: document.generatedAt)
            }
            let archive = try writer.finish()
            let attributes = try fm.attributesOfItem(atPath: outputURL.path)
            let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard bytes == Int64(archive.archiveBytes) else { throw CaptureAnalysisArchiveError.archiveSizeMismatch }
            _ = try fm.replaceItemAt(zipURL, withItemAt: outputURL)
        } catch {
            try? fm.removeItem(at: outputURL)
            throw error
        }

        let verifiedReader = try ZipArchiveReader(url: zipURL)
        let verifiedManifest = try DateCoding.decodeJSON(CaptureManifest.self, from: try verifiedReader.data(for: "manifest.json"))
        let verifiedAttributes = try fm.attributesOfItem(atPath: zipURL.path)
        let verifiedBytes = (verifiedAttributes[.size] as? NSNumber)?.int64Value ?? 0
        return CaptureAnalysisInstallResult(manifest: verifiedManifest, archiveByteSize: verifiedBytes)
    }
}
