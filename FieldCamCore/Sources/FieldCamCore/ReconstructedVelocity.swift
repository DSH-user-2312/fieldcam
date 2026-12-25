import Foundation

// MARK: - Reconstructed velocity (derived post-capture dataset)

public enum SpatialReconstructionQuality: String, Codable, CaseIterable, Sendable {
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

public enum SpatialReconstructionMethod: String, Codable, CaseIterable, Sendable {
    case lidarDepthFlow = "lidar_depth_assisted_flow"
    case gpsScaledFlow = "gps_speed_scaled_flow"
    case pedometerScaledFlow = "pedometer_scaled_flow"

    public var displayName: String {
        switch self {
        case .lidarDepthFlow: return "LiDAR depth-assisted frame flow"
        case .gpsScaledFlow: return "Frame flow scaled by GPS speed"
        case .pedometerScaledFlow: return "Frame flow scaled by pedometer"
        }
    }
}

public enum SpatialScaleFallback: String, Codable, Sendable {
    case gps
    case pedometer
}

/// One adjacent-frame-pair observation produced on-device by the app's Vision extractor.
/// `translationXPixels`/`translationYPixels` are the alignment translation required to move the
/// newer image onto the earlier image (so they also describe camera movement in the upright image
/// plane). `depthMeters` is the mean valid LiDAR depth near the interval, when available.
public struct VisualMotionObservation: Equatable, Sendable {
    public var startTime: Date
    public var endTime: Date
    public var translationXPixels: Double
    public var translationYPixels: Double
    public var depthMeters: Double?
    public var focalLengthPixels: Double?
    public var focalLengthIsApproximate: Bool
    /// A coarse interval distance from GPS speed (or a pedometer) used only when LiDAR depth is absent.
    public var fallbackDistanceMeters: Double?
    public var fallbackSource: SpatialScaleFallback?
    public var headingDegrees: Double?
    public var gpsCourseDegrees: Double?
    public var rotationMagnitudeDegrees: Double
    public var accelerationRmsG: Double
    public var hasMotionContext: Bool
    public var hasOrientationContext: Bool

    public init(
        startTime: Date,
        endTime: Date,
        translationXPixels: Double,
        translationYPixels: Double,
        depthMeters: Double? = nil,
        focalLengthPixels: Double? = nil,
        focalLengthIsApproximate: Bool = true,
        fallbackDistanceMeters: Double? = nil,
        fallbackSource: SpatialScaleFallback? = nil,
        headingDegrees: Double? = nil,
        gpsCourseDegrees: Double? = nil,
        rotationMagnitudeDegrees: Double = 0,
        accelerationRmsG: Double = 0,
        hasMotionContext: Bool = false,
        hasOrientationContext: Bool = false
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.translationXPixels = translationXPixels
        self.translationYPixels = translationYPixels
        self.depthMeters = depthMeters
        self.focalLengthPixels = focalLengthPixels
        self.focalLengthIsApproximate = focalLengthIsApproximate
        self.fallbackDistanceMeters = fallbackDistanceMeters
        self.fallbackSource = fallbackSource
        self.headingDegrees = headingDegrees
        self.gpsCourseDegrees = gpsCourseDegrees
        self.rotationMagnitudeDegrees = rotationMagnitudeDegrees
        self.accelerationRmsG = accelerationRmsG
        self.hasMotionContext = hasMotionContext
        self.hasOrientationContext = hasOrientationContext
    }
}

/// A derived velocity estimate for one frame interval. This is never written into GPS or pedometer data.
public struct ReconstructedVelocitySample: Codable, Equatable, Sendable {
    /// End of the image interval (on the same host clock as recorded sensor timestamps).
    public var timestamp: Date
    public var intervalSeconds: Double
    public var estimatedSpeedMetersPerSecond: Double
    public var distanceMeters: Double
    public var cumulativeDistanceMeters: Double
    /// Movement direction in the upright image frame: 0 = image-up, 90 = image-right.
    public var relativeDirectionDegrees: Double
    /// Degrees clockwise from true north when GPS course or orientation heading was available.
    public var worldDirectionDegrees: Double?
    public var imageTranslationXPixels: Double
    public var imageTranslationYPixels: Double
    public var imageTranslationMagnitudePixels: Double
    public var depthMeters: Double?
    public var focalLengthPixels: Double?
    public var focalLengthIsApproximate: Bool
    public var confidence: Double
    public var quality: SpatialReconstructionQuality
    public var method: SpatialReconstructionMethod
}

public struct ReconstructedVelocitySummary: Codable, Equatable, Sendable {
    public var sampleCount: Int
    public var videoDurationSeconds: Double
    public var analyzedDurationSeconds: Double
    public var startTime: Date
    public var endTime: Date
    public var totalDistanceMeters: Double
    public var meanSpeedMetersPerSecond: Double
    public var maximumSpeedMetersPerSecond: Double
    public var meanConfidence: Double
    public var minimumConfidence: Double
    public var maximumConfidence: Double
    public var quality: SpatialReconstructionQuality
    public var methodCounts: [String: Int]
    public var depthBackedCount: Int
    public var gpsScaledCount: Int
    public var pedometerScaledCount: Int
    public var skippedObservationCount: Int
    public var warnings: [String]
}

public struct ReconstructedVelocityDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var captureId: UUID
    public var generatedAt: Date
    public var algorithm: String
    public var algorithmName: String
    public var algorithmVersion: String
    public var dataSources: [String]
    public var summary: ReconstructedVelocitySummary
    public var samples: [ReconstructedVelocitySample]
}

public enum ReconstructedVelocityError: Error, LocalizedError, Equatable {
    case noObservations
    case noUsableMotion

    public var errorDescription: String? {
        switch self {
        case .noObservations:
            return "No adjacent video-frame motion observations were produced for this capture."
        case .noUsableMotion:
            return "No usable motion could be reconstructed. This needs distinguishable video frames plus LiDAR depth or a valid GPS speed for scale; the capture may be too short, too still, or lack both."
        }
    }
}

/// Deterministic, sparse translational-flow analyzer.
///
/// Metric scale comes from frame translation x mean LiDAR depth / focal length. If depth is not
/// available, the interval distance is taken from the available GPS-speed scale instead and the
/// confidence is explicitly capped in the low band. This is an experimental reconstruction rather
/// than a calibrated full 6-DOF visual-inertial odometry system.
public enum ReconstructedVelocityAnalyzer {
    public static let algorithm = "depth_assisted_sparse_frame_flow"
    public static let algorithmName = "Depth-assisted sparse frame-flow reconstruction"
    public static let algorithmVersion = "0.1-experimental"
    public static let maximumIntervalSeconds: TimeInterval = 10.0
    public static let maximumPlausibleSpeedMetersPerSecond: Double = 75.0

    public static func analyze(
        captureId: UUID,
        generatedAt: Date = Date(),
        observations: [VisualMotionObservation],
        videoDurationSeconds: Double
    ) throws -> ReconstructedVelocityDocument {
        guard !observations.isEmpty else { throw ReconstructedVelocityError.noObservations }

        let ordered = observations.sorted { $0.startTime < $1.startTime }
        var samples: [ReconstructedVelocitySample] = []
        var skipped = 0
        var cumulativeDistance = 0.0
        var depthBacked = 0
        var gpsScaled = 0
        var pedometerScaled = 0
        var approximateFocalCount = 0
        var heavyRotationCount = 0
        var hasMotionContext = false
        var hasOrientationContext = false
        var firstStart: Date?
        var lastEnd: Date?

        for observation in ordered {
            let interval = observation.endTime.timeIntervalSince(observation.startTime)
            let magnitude = hypot(observation.translationXPixels, observation.translationYPixels)
            guard interval >= 0.04, interval <= maximumIntervalSeconds,
                  observation.translationXPixels.isFinite, observation.translationYPixels.isFinite,
                  magnitude.isFinite, magnitude >= 0.25 else {
                skipped += 1
                continue
            }

            let method: SpatialReconstructionMethod
            let distance: Double
            if let depth = observation.depthMeters, let focal = observation.focalLengthPixels,
               depth.isFinite, focal.isFinite, depth > 0.15, depth < 200, focal > 20 {
                method = .lidarDepthFlow
                distance = magnitude / focal * depth
                depthBacked += 1
                if observation.focalLengthIsApproximate { approximateFocalCount += 1 }
            } else if let fallback = observation.fallbackDistanceMeters,
                      fallback.isFinite, fallback >= 0 {
                if observation.fallbackSource == .pedometer {
                    method = .pedometerScaledFlow
                    pedometerScaled += 1
                } else {
                    method = .gpsScaledFlow
                    gpsScaled += 1
                }
                distance = fallback
            } else {
                skipped += 1
                continue
            }

            let speed = distance / interval
            guard distance.isFinite, speed.isFinite, speed >= 0,
                  speed <= maximumPlausibleSpeedMetersPerSecond else {
                skipped += 1
                continue
            }

            let isDepth = method == .lidarDepthFlow
            var confidence = isDepth ? 0.68 : 0.28
            if isDepth && observation.focalLengthIsApproximate { confidence -= 0.06 }
            if observation.rotationMagnitudeDegrees > 3 {
                confidence -= min(0.24, (observation.rotationMagnitudeDegrees - 3) / 30 * 0.24)
                heavyRotationCount += 1
            }
            if observation.accelerationRmsG > 2.5 { confidence -= 0.04 }
            if magnitude < 0.75 { confidence -= 0.05 }
            if !isDepth { confidence = min(confidence, 0.32) }
            confidence = min(0.76, max(0.08, confidence))
            let quality: SpatialReconstructionQuality = isDepth && confidence >= 0.55 ? .fair : .low

            let relativeDirection = normalizedDegrees(atan2(observation.translationXPixels, -observation.translationYPixels) * 180 / .pi)
            var worldDirection: Double?
            if let course = observation.gpsCourseDegrees, course.isFinite, course >= 0 {
                worldDirection = normalizedDegrees(course)
            } else if observation.hasOrientationContext,
                      let heading = observation.headingDegrees, heading.isFinite, heading >= 0 {
                worldDirection = normalizedDegrees(heading + relativeDirection)
            }

            cumulativeDistance += distance
            let sample = ReconstructedVelocitySample(
                timestamp: observation.endTime,
                intervalSeconds: interval,
                estimatedSpeedMetersPerSecond: speed,
                distanceMeters: distance,
                cumulativeDistanceMeters: cumulativeDistance,
                relativeDirectionDegrees: relativeDirection,
                worldDirectionDegrees: worldDirection,
                imageTranslationXPixels: observation.translationXPixels,
                imageTranslationYPixels: observation.translationYPixels,
                imageTranslationMagnitudePixels: magnitude,
                depthMeters: isDepth ? observation.depthMeters : nil,
                focalLengthPixels: isDepth ? observation.focalLengthPixels : nil,
                focalLengthIsApproximate: observation.focalLengthIsApproximate,
                confidence: confidence,
                quality: quality,
                method: method
            )
            samples.append(sample)
            if firstStart == nil { firstStart = observation.startTime }
            lastEnd = observation.endTime
            if observation.hasMotionContext { hasMotionContext = true }
            if observation.hasOrientationContext { hasOrientationContext = true }
        }

        guard let first = samples.first, let last = samples.last else { throw ReconstructedVelocityError.noUsableMotion }
        let analyzedDuration = samples.reduce(0) { $0 + $1.intervalSeconds }
        let times = samples.map { $0.estimatedSpeedMetersPerSecond }
        let confidences = samples.map { $0.confidence }
        let total = samples.reduce(0.0) { $0 + $1.distanceMeters }
        let meanConfidence = confidences.reduce(0, +) / Double(confidences.count)
        let depthShare = Double(depthBacked) / Double(samples.count)
        let quality: SpatialReconstructionQuality = (gpsScaled == 0 && pedometerScaled == 0 && depthShare >= 0.7 && meanConfidence >= 0.55) ? .fair : .low

        var warnings: [String] = []
        if skipped > 0 { warnings.append("\(skipped) frame intervals were skipped because registration, scale or plausibility checks failed.") }
        if depthBacked == 0 { warnings.append("No LiDAR-depth-scaled observations were usable. This result is a fallback and is not depth-derived.") }
        if gpsScaled > 0 { warnings.append("\(gpsScaled) intervals use GPS speed as their scale because LiDAR depth was unavailable; their confidence is capped at 32%.") }
        if pedometerScaled > 0 { warnings.append("\(pedometerScaled) intervals use pedometer speed as their scale; their confidence is capped at 32%.") }
        if approximateFocalCount > 0 { warnings.append("\(approximateFocalCount) depth-scaled intervals used an estimated focal length because calibrated camera intrinsics were unavailable for the sampled frame.") }
        if heavyRotationCount > 0 { warnings.append("\(heavyRotationCount) intervals had significant device rotation; their confidence was reduced because pure translation flow cannot fully compensate for rotation.") }
        let videoDuration = max(0, videoDurationSeconds)
        if videoDuration > 0, analyzedDuration < videoDuration * 0.5 { warnings.append("Only \(String(format: "%.1f", analyzedDuration)) s of \(String(format: "%.1f", videoDuration)) s was covered by usable observations; distance is a lower bound over the gaps.") }
        warnings.append("Experimental sparse translational flow: one translation and one mean scene-depth value per frame pair. It is not full 6-DOF visual-inertial odometry or a calibrated accuracy guarantee.")

        var methodCounts: [String: Int] = [:]
        for sample in samples { methodCounts[sample.method.rawValue, default: 0] += 1 }

        var dataSources = ["video.frame_pair_translation", "video.timestamps"]
        if depthBacked > 0 { dataSources.append("lidar.depth_mean") }
        if hasMotionContext { dataSources.append("motion.rotation_and_acceleration_context") }
        if hasOrientationContext { dataSources.append("orientation.heading_context") }
        if gpsScaled > 0 { dataSources.append("location.gps_speed_scale") }
        if pedometerScaled > 0 { dataSources.append("pedometer.speed_scale") }
        if approximateFocalCount > 0 { dataSources.append("video.estimated_focal_length") }

        let summary = ReconstructedVelocitySummary(
            sampleCount: samples.count,
            videoDurationSeconds: videoDuration,
            analyzedDurationSeconds: analyzedDuration,
            startTime: firstStart ?? first.timestamp,
            endTime: lastEnd ?? last.timestamp,
            totalDistanceMeters: total,
            meanSpeedMetersPerSecond: analyzedDuration > 0 ? total / analyzedDuration : 0,
            maximumSpeedMetersPerSecond: times.max() ?? 0,
            meanConfidence: meanConfidence,
            minimumConfidence: confidences.min() ?? 0,
            maximumConfidence: confidences.max() ?? 0,
            quality: quality,
            methodCounts: methodCounts,
            depthBackedCount: depthBacked,
            gpsScaledCount: gpsScaled,
            pedometerScaledCount: pedometerScaled,
            skippedObservationCount: skipped,
            warnings: warnings
        )
        return ReconstructedVelocityDocument(
            schemaVersion: 1,
            captureId: captureId,
            generatedAt: generatedAt,
            algorithm: algorithm,
            algorithmName: algorithmName,
            algorithmVersion: algorithmVersion,
            dataSources: dataSources,
            summary: summary,
            samples: samples
        )
    }

    private static func normalizedDegrees(_ value: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: 360)
        return remainder < 0 ? remainder + 360 : remainder
    }
}

// MARK: - Derived CSV

public extension CaptureCSV {
    static let reconstructedVelocityHeader = "timestamp_iso,timestamp_unix,elapsed_s,interval_s,estimated_speed_mps,distance_m,cumulative_distance_m,relative_direction_deg,world_direction_deg,confidence,quality,method"

    static func reconstructedVelocityRow(_ sample: ReconstructedVelocitySample, captureStart: Date) -> String {
        [
            DateCoding.iso8601String(from: sample.timestamp),
            NumberText.fixed(DateCoding.unixSeconds(sample.timestamp), decimals: 3),
            NumberText.fixed(sample.timestamp.timeIntervalSince(captureStart), decimals: 3),
            NumberText.fixed(sample.intervalSeconds, decimals: 3),
            NumberText.fixed(sample.estimatedSpeedMetersPerSecond, decimals: 3),
            NumberText.fixed(sample.distanceMeters, decimals: 3),
            NumberText.fixed(sample.cumulativeDistanceMeters, decimals: 3),
            NumberText.fixed(sample.relativeDirectionDegrees, decimals: 1),
            NumberText.optional(sample.worldDirectionDegrees, decimals: 1),
            NumberText.fixed(sample.confidence, decimals: 4),
            sample.quality.rawValue,
            sample.method.rawValue
        ].joined(separator: ",")
    }

    static func reconstructedVelocityCSV(_ samples: [ReconstructedVelocitySample], captureStart: Date) -> Data {
        var lines = [reconstructedVelocityHeader]
        lines.reserveCapacity(samples.count + 1)
        for sample in samples { lines.append(reconstructedVelocityRow(sample, captureStart: captureStart)) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}

// MARK: - Derived archive installation

public extension CaptureAnalysisArchive {
    static let reconstructedVelocityJSONPath = "data/reconstructed_velocity.json"
    static let reconstructedVelocityCSVPath = "data/reconstructed_velocity.csv"
    static let reconstructedVelocityRoles: Set<String> = [
        "reconstructed-velocity-json",
        "reconstructed-velocity-csv",
        "spatial-analysis-summary"
    ]
    static let reconstructedVelocityPaths: Set<String> = [
        reconstructedVelocityJSONPath,
        reconstructedVelocityCSVPath,
        spatialAnalysisSummaryPath
    ]

    static func hasReconstructedVelocity(_ manifest: CaptureManifest) -> Bool {
        manifest.files.contains { reconstructedVelocityRoles.contains($0.role) }
    }

    static func summaryEntry(for document: ReconstructedVelocityDocument) -> SpatialAnalysisEntry {
        SpatialAnalysisEntry(
            kind: "reconstructed_velocity",
            algorithm: document.algorithm,
            algorithmVersion: document.algorithmVersion,
            status: "experimental",
            dataSources: document.dataSources,
            sampleCount: document.samples.count,
            startTime: document.summary.startTime,
            endTime: document.summary.endTime,
            quality: document.summary.quality == .good ? .good : (document.summary.quality == .fair ? .fair : .low),
            meanConfidence: document.summary.meanConfidence,
            warnings: document.summary.warnings,
            derivedFiles: [
                reconstructedVelocityJSONPath,
                reconstructedVelocityCSVPath,
                spatialAnalysisSummaryPath
            ]
        )
    }

    /// Read the existing summary so one derived analysis never erases another analysis' index entry.
    static func mergedSpatialSummary(
        reader: ZipArchiveReader, captureId: UUID, generatedAt: Date,
        replacingKind: String, newEntries: [SpatialAnalysisEntry]
    ) throws -> SpatialAnalysisSummaryDocument {
        var existing: [SpatialAnalysisEntry] = []
        if reader.contains(spatialAnalysisSummaryPath) {
            let document = try DateCoding.decodeJSON(
                SpatialAnalysisSummaryDocument.self,
                from: try reader.data(for: spatialAnalysisSummaryPath)
            )
            guard document.captureId == captureId else { throw CaptureAnalysisArchiveError.captureIdentifierMismatch }
            existing = document.analyses
        }
        return SpatialAnalysisSummaryDocument(
            schemaVersion: 1,
            captureId: captureId,
            generatedAt: generatedAt,
            analyses: existing.filter { $0.kind != replacingKind } + newEntries
        )
    }

    /// Add or replace the reconstructed-velocity JSON/CSV and update the shared analysis index. The
    /// original media, depth, sensor, GPS and altitude-derived files are not edited.
    static func installReconstructedVelocity(
        _ document: ReconstructedVelocityDocument,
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
            let temporary = fm.temporaryDirectory.appendingPathComponent("fieldcam-velocity-\(UUID().uuidString)", isDirectory: true)
            try reader.extractAll(to: temporary)
            directory = temporary
            ownedDirectory = temporary
        }
        defer { if let ownedDirectory { try? fm.removeItem(at: ownedDirectory) } }

        for file in original.files where !reconstructedVelocityRoles.contains(file.role) && !reconstructedVelocityPaths.contains(file.path) {
            let source = directory.appendingPathComponent(file.path)
            guard fm.fileExists(atPath: source.path) else { throw CaptureAnalysisArchiveError.missingExtractedFile(file.path) }
            let digest = try FileDigestReader.compute(fileURL: source)
            guard digest.byteSize == file.byteSize, digest.sha256 == file.sha256 else {
                throw CaptureAnalysisArchiveError.originalMemberIntegrityMismatch(file.path)
            }
        }

        let summaryDoc = try mergedSpatialSummary(
            reader: reader, captureId: document.captureId, generatedAt: document.generatedAt,
            replacingKind: "reconstructed_velocity", newEntries: [summaryEntry(for: document)]
        )
        let jsonData = try DateCoding.encodeJSON(document, prettyPrinted: true)
        let csvData = CaptureCSV.reconstructedVelocityCSV(document.samples, captureStart: original.window.start)
        let summaryData = try DateCoding.encodeJSON(summaryDoc, prettyPrinted: true)
        let derived: [(path: String, role: String, contentType: String, data: Data)] = [
            (reconstructedVelocityJSONPath, "reconstructed-velocity-json", "application/json", jsonData),
            (reconstructedVelocityCSVPath, "reconstructed-velocity-csv", "text/csv", csvData),
            (spatialAnalysisSummaryPath, "spatial-analysis-summary", "application/json", summaryData)
        ]

        var manifest = original
        manifest.files = original.files.filter {
            !reconstructedVelocityRoles.contains($0.role) && !reconstructedVelocityPaths.contains($0.path)
        }
        for item in derived {
            manifest.files.append(CaptureFile(
                path: item.path, role: item.role, contentType: item.contentType,
                byteSize: item.data.count, sha256: SHA256.hexDigest(item.data), recordCount: document.samples.count
            ))
        }
        let manifestData = try DateCoding.encodeJSON(manifest, prettyPrinted: true)

        let outputURL = zipURL.deletingLastPathComponent()
            .appendingPathComponent(".\(zipURL.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).velocity.zip")
        do {
            let writer = try ZipArchiveWriter(outputURL: outputURL)
            var wroteManifest = false
            for entry in reader.entries {
                if entry.path.hasSuffix("/") { continue }
                if reconstructedVelocityPaths.contains(entry.path) { continue }
                let source = directory.appendingPathComponent(entry.path)
                guard fm.fileExists(atPath: source.path) else { throw CaptureAnalysisArchiveError.missingExtractedFile(entry.path) }
                if entry.path == "manifest.json" {
                    try writer.addEntry(path: entry.path, data: manifestData, modificationDate: modificationDate)
                    wroteManifest = true
                } else {
                    try writer.addEntry(path: entry.path, fileURL: source, modificationDate: modificationDate)
                }
            }
            guard wroteManifest else { throw CaptureAnalysisArchiveError.missingManifest }
            for item in derived { try writer.addEntry(path: item.path, data: item.data, modificationDate: document.generatedAt) }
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
