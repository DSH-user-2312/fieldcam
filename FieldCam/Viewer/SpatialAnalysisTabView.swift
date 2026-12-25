import SwiftUI

/// Phase 3 of post-capture spatial analysis: optional on-device reconstruction of motion from
/// sampled video frames. LiDAR depth supplies metric scale when recorded; otherwise GPS speed
/// can provide a clearly low-confidence scale fallback. Original recording and samples never change.
struct SpatialAnalysisTabView: View {
    let loaded: LoadedCapture
    @ObservedObject var model: CaptureDetailModel
    let onAnalyze: () -> Void

    private var document: ReconstructedVelocityDocument? { loaded.reconstructedVelocity }
    private var hasDepth: Bool { (loaded.depthRecording?.frameCount ?? 0) > 0 }
    private var isVideo: Bool { loaded.manifest.kind == .video }
    private var isBusy: Bool { model.isAnalyzingSpatial || model.isAnalyzingAltitude }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(
                title: "Motion reconstruction",
                subtitle: "Optional on-device analysis of sampled video frames. LiDAR depth gives metric scale when recorded; otherwise GPS speed can provide a low-confidence fallback. Only derived files are added."
            )

            if model.isAnalyzingSpatial {
                progressCard
            } else if let document {
                resultView(document)
            } else {
                introductionView
            }

            VStack(alignment: .leading, spacing: 8) {
                PrimaryActionButton(
                    title: document == nil ? "Analyze motion" : "Recompute motion",
                    icon: "figure.run",
                    isLoading: model.isAnalyzingSpatial,
                    disabled: !isVideo || isBusy,
                    action: onAnalyze
                )
                .accessibilityIdentifier("analysis.runSpatial")
                if !isVideo {
                    Text("Spatial reconstruction needs a video capture; there is no frame sequence in a photo.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !hasDepth {
                    Text("This capture has no LiDAR depth index. The analysis may fall back to GPS-speed-scaled frame flow (low confidence) and may decline if there is no usable scale.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("LiDAR depth index: \(loaded.depthRecording?.frameCount ?? 0) frames. Up to 120 video frames are sampled regardless of recording length.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let document, !model.isAnalyzingSpatial {
                derivedFilesView(document)
            }
        }
    }

    private var introductionView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("No motion reconstruction yet", systemImage: "figure.run")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Text("FieldCam compares adjacent sampled frames with a sparse translational registration and uses the average LiDAR depth of the matching interval to scale motion into metres. Gyroscope, accelerometer, orientation, GPS course and GPS speed add context and quality limits.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("The result is an experimental estimate of speed over time, direction, distance and confidence. It is not a replacement for GPS speed or the pedometer estimate, and it never edits the video, depth, sensor or GPS files.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().tint(Theme.accent)
                Text(model.spatialAnalysisStatus ?? "Analyzing motion…")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
            }
            ProgressView(value: model.spatialAnalysisProgress)
                .tint(Theme.accent)
                .accessibilityIdentifier("analysis.spatial.progress")
            Text("Frame registration runs locally. Original files are read-only; derived files are written only after the analysis finishes.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
        }
        .cardStyle()
    }

    private func resultView(_ document: ReconstructedVelocityDocument) -> some View {
        let summary = document.summary
        let samples = document.samples
        let base = samples.first?.timestamp ?? loaded.manifest.window.shutter
        let speedSeries = ChartData.series(
            name: "Reconstructed", color: Theme.accent,
            x: samples.map { $0.timestamp.timeIntervalSince(base) },
            y: samples.map { $0.estimatedSpeedMetersPerSecond }
        )
        let gpsSamples = loaded.locationSamples.filter {
            $0.timestamp >= summary.startTime && $0.timestamp <= summary.endTime
                && $0.speed.isFinite && $0.speed >= 0
        }
        var series = [speedSeries]
        if !gpsSamples.isEmpty {
            series.append(ChartData.series(
                name: "Raw GPS speed", color: Theme.teal,
                x: gpsSamples.map { $0.timestamp.timeIntervalSince(base) },
                y: gpsSamples.map { $0.speed }
            ))
        }
        let confidencePercent = Int((summary.meanConfidence * 100).rounded())
        let worldBearingCount = samples.filter { $0.worldDirectionDegrees != nil }.count
        let hasFallback = summary.gpsScaledCount > 0 || summary.pedometerScaledCount > 0
        let lastDirection = samples.last?.worldDirectionDegrees.map { String(format: "%.0f°", $0) } ?? "relative only"

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Reconstructed motion")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityIdentifier("analysis.spatial.result")
                Spacer(minLength: 8)
                TagPill(text: summary.quality.displayName.uppercased(), icon: "checkmark.seal.fill", tint: qualityTint(summary.quality))
            }

            if hasFallback {
                Label("No LiDAR scale was usable for some or all intervals: this is a low-confidence fallback, not a depth-derived velocity.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardStyle(padding: 12)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", title: "DISTANCE TRAVELLED", value: String(format: "%.2f", summary.totalDistanceMeters), unit: "m", tint: Theme.teal)
                StatTile(icon: "speedometer", title: "MEAN SPEED", value: String(format: "%.2f", summary.meanSpeedMetersPerSecond), unit: "m/s", tint: Theme.accent)
                StatTile(icon: "checkmark.seal.fill", title: "CONFIDENCE", value: "\(confidencePercent)", unit: "%", tint: Theme.violet)
                StatTile(icon: "circle.dotted", title: "LAST DIRECTION", value: lastDirection, tint: Theme.sky)
            }

            TelemetryChartCard(
                title: "Reconstructed speed vs raw GPS speed",
                unit: "metres per second (m/s)",
                series: series,
                footnote: "Reconstructed is derived frame-by-frame from sampled flow and depth/scale. Raw GPS speed is the original sample series, shown unchanged for comparison. Lower confidence intervals are not drawn differently."
            )

            SummaryCard(title: "Motion reconstruction summary", icon: "figure.run", tint: Theme.accent, rows: summaryRows(document))

            VStack(alignment: .leading, spacing: 6) {
                Label("How to read the direction", systemImage: "safari.fill")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Each row has a relative direction in the upright image frame (0° = image-up, 90° = image-right). A world direction clockwise from true north is available for \(worldBearingCount) of \(samples.count) intervals, using GPS course when present or the orientation heading plus relative flow otherwise. Treat bearing as approximate.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .cardStyle(padding: 14)

            if !summary.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Quality notes", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                    ForEach(Array(summary.warnings.enumerated()), id: \.offset) { _, warning in
                        Text(warning)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .cardStyle(padding: 14)
            }

            Text("Confidence is a bounded heuristic score (0–1), not a statistical probability. Depth-derived intervals are capped at 76%; GPS/pedometer-scaled fallbacks are capped at 32%. This sparse method cannot recover full rotation or every degree of camera motion.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func summaryRows(_ document: ReconstructedVelocityDocument) -> [(String, String)] {
        let summary = document.summary
        let methodText = summary.methodCounts
            .sorted { $0.value > $1.value }
            .map { key, value in
                let name = SpatialReconstructionMethod(rawValue: key)?.displayName ?? key
                return "\(name): \(value)"
            }
            .joined(separator: " · ")
        return [
            ("Algorithm", "\(document.algorithmName) · v\(document.algorithmVersion)"),
            ("Quality", summary.quality.displayName),
            ("Method mix", methodText.isEmpty ? "—" : methodText),
            ("Depth-backed / GPS-scaled / pedometer-scaled", "\(summary.depthBackedCount) / \(summary.gpsScaledCount) / \(summary.pedometerScaledCount)"),
            ("Derived intervals", "\(summary.sampleCount) · \(String(format: "%.1f", summary.analyzedDurationSeconds)) s analyzed of \(String(format: "%.1f", summary.videoDurationSeconds)) s"),
            ("Distance travelled", String(format: "%.2f m", summary.totalDistanceMeters)),
            ("Mean / max speed", String(format: "%.2f / %.2f m/s", summary.meanSpeedMetersPerSecond, summary.maximumSpeedMetersPerSecond)),
            ("Per-sample confidence", String(format: "mean %.0f%% · %.0f–%.0f%%", summary.meanConfidence * 100, summary.minimumConfidence * 100, summary.maximumConfidence * 100)),
            ("Skipped intervals", "\(summary.skippedObservationCount)"),
            ("Time range (UTC)", "\(DateCoding.iso8601String(from: summary.startTime)) → \(DateCoding.iso8601String(from: summary.endTime))")
        ]
    }

    private func derivedFilesView(_ document: ReconstructedVelocityDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Derived motion files")
            ForEach([
                CaptureAnalysisArchive.reconstructedVelocityJSONPath,
                CaptureAnalysisArchive.reconstructedVelocityCSVPath,
                CaptureAnalysisArchive.spatialAnalysisSummaryPath
            ], id: \.self) { path in
                Label(path, systemImage: path.hasSuffix(".csv") ? "tablecells" : "doc.text")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text("Stored inside this capture ZIP as separate derived files. The original video, LiDAR depth, GPS, orientation and motion files stay byte-identical. Open the Files tab to preview or share the raw JSON/CSV.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private func qualityTint(_ quality: SpatialReconstructionQuality) -> Color {
        switch quality {
        case .good: return Theme.success
        case .fair: return Theme.accent
        case .low: return Theme.danger
        }
    }
}
