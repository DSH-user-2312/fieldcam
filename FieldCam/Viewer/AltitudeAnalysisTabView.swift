import SwiftUI

/// Phase 1 of post-capture spatial analysis: optional, on-device GPS + barometer altitude fusion.
/// The result is a separate derived dataset inside the capture ZIP; raw samples remain untouched.
struct AltitudeAnalysisTabView: View {
    let loaded: LoadedCapture
    @ObservedObject var model: CaptureDetailModel
    let onAnalyze: () -> Void

    private var document: ReconstructedAltitudeDocument? { loaded.reconstructedAltitude }

    private var canAnalyze: Bool {
        !loaded.locationDataOmitted && !loaded.sensorDataOmitted
            && !loaded.locationSamples.isEmpty && !loaded.sensorSamples.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(
                title: "Altitude analysis",
                subtitle: "Optional on-device post-processing of recorded GPS and barometer samples. Only derived files are added; original data is untouched."
            )

            if model.isAnalyzingAltitude {
                progressCard
            }
            if let document {
                resultView(document)
            } else {
                introductionView
            }

            VStack(alignment: .leading, spacing: 8) {
                PrimaryActionButton(
                    title: document == nil ? "Analyze altitude" : "Recompute altitude",
                    icon: "chart.line.uptrend.xyaxis",
                    isLoading: model.isAnalyzingAltitude,
                    disabled: !canAnalyze || model.isAnalyzingAltitude,
                    action: onAnalyze
                )
                .accessibilityIdentifier("analysis.runAltitude")
                if !canAnalyze && !model.isAnalyzingAltitude {
                    Text("This capture needs loaded GPS altitude and barometer samples to run. Long captures whose samples stay on disk are not supported yet.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let document {
                derivedFilesView(document)
            }
        }
    }

    private var introductionView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("No altitude analysis yet", systemImage: "chart.line.uptrend.xyaxis")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Text("This reconstruction uses the barometer's high-rate relative-altitude changes, anchored to the recorded GPS altitude using each fix's vertical accuracy. It writes a separate JSON/CSV series, a summary, this series' offset and confidence; it never edits GPS, pressure or relative-altitude samples.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Everything runs locally on this device. Re-running replaces only the derived altitude files with a fresh result.")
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
                Text(model.altitudeAnalysisStatus ?? "Analyzing altitude…")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
            }
            ProgressView(value: model.altitudeAnalysisProgress)
                .tint(Theme.accent)
                .accessibilityIdentifier("analysis.progress")
            Text("The original samples are read-only; the derived files are written only after the calculation finishes.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
        }
        .cardStyle()
    }

    @ViewBuilder
    private func resultView(_ document: ReconstructedAltitudeDocument) -> some View {
        let summary = document.summary
        let samples = document.samples
        let base = samples.first?.timestamp ?? loaded.manifest.window.start
        let fusedX = samples.map { $0.timestamp.timeIntervalSince(base) }
        let fusedY = samples.map { $0.fusedAltitudeMeters }
        let gpsSamples = loaded.locationSamples.filter { $0.altitude.isFinite }
        let gpsX = gpsSamples.map { $0.timestamp.timeIntervalSince(base) }
        let gpsY = gpsSamples.map { $0.altitude }
        let confidencePercent = Int((summary.meanConfidence * 100).rounded())
        var chartSeries = [ChartData.series(name: "Reconstructed", color: Theme.accent, x: fusedX, y: fusedY)]
        if !gpsSamples.isEmpty {
            chartSeries.append(ChartData.series(name: "Raw GPS", color: Theme.teal, x: gpsX, y: gpsY))
        }

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Reconstructed altitude")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityIdentifier("analysis.result")
                Spacer(minLength: 8)
                TagPill(text: summary.quality.displayName.uppercased(), icon: "checkmark.seal.fill", tint: qualityTint(summary.quality))
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(icon: "arrow.up.circle.fill", title: "END ALTITUDE", value: String(format: "%.2f", summary.endFusedAltitudeMeters), unit: "m", tint: Theme.teal)
                StatTile(icon: "scope", title: "GPS ANCHORS", value: "\(summary.matchedGPSAnchorCount)", tint: Theme.accent)
                StatTile(icon: "plusminus", title: "BARO OFFSET", value: String(format: "%+.2f", summary.offsetMeters), unit: "m", tint: Theme.sky)
                StatTile(icon: "checkmark.seal.fill", title: "CONFIDENCE", value: "\(confidencePercent)", unit: "%", tint: Theme.violet)
            }

            TelemetryChartCard(
                title: "Fused vs original GPS altitude",
                unit: "meters (MSL)",
                series: chartSeries,
                footnote: "Reconstructed uses barometric change anchored by GPS. Raw GPS is shown unchanged for comparison."
            )

            SummaryCard(title: "Altitude fusion summary", icon: "waveform.path.ecg", tint: Theme.teal, rows: summaryRows(summary))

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

            Text("Confidence is a bounded heuristic score (0–1) based on GPS vertical accuracy, matched-fix count and time since the nearest anchor. It is not a statistical probability.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func summaryRows(_ summary: ReconstructedAltitudeSummary) -> [(String, String)] {
        [
            ("Algorithm", "\(AltitudeFusion.algorithmName) · v\(AltitudeFusion.algorithmVersion)"),
            ("Quality", summary.quality.displayName),
            ("Per-sample confidence", String(format: "mean %.0f%% · %.0f–%.0f%%", summary.meanConfidence * 100, summary.minimumConfidence * 100, summary.maximumConfidence * 100)),
            ("Derived samples", "\(summary.sampleCount) · \(String(format: "%.1f", summary.durationSeconds)) s"),
            ("GPS input fixes", "\(summary.gpsFixCount) · \(summary.matchedGPSAnchorCount) matched"),
            ("Barometer input samples", "\(summary.barometerSampleCount)"),
            ("Fused range", String(format: "%.2f … %.2f m", summary.minFusedAltitudeMeters, summary.maxFusedAltitudeMeters)),
            ("Start / end fused altitude", String(format: "%.2f / %.2f m", summary.startFusedAltitudeMeters, summary.endFusedAltitudeMeters)),
            ("GPS–barometer offset", String(format: "%+.2f m", summary.offsetMeters)),
            ("Offset uncertainty", String(format: "±%.2f m", summary.offsetUncertaintyMeters)),
            ("Residual standard deviation", String(format: "%.2f m", summary.residualStdDevMeters)),
            ("Median GPS vertical accuracy", String(format: "±%.2f m", summary.medianGpsVerticalAccuracyMeters)),
            ("Time range (UTC)", "\(DateCoding.iso8601String(from: summary.startTime)) → \(DateCoding.iso8601String(from: summary.endTime))")
        ]
    }

    private func derivedFilesView(_ document: ReconstructedAltitudeDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Derived data files")
            ForEach([CaptureAnalysisArchive.reconstructedAltitudeJSONPath, CaptureAnalysisArchive.reconstructedAltitudeCSVPath, CaptureAnalysisArchive.spatialAnalysisSummaryPath], id: \.self) { path in
                Label(path, systemImage: path.hasSuffix(".csv") ? "tablecells" : "doc.text")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text("Stored inside this capture's ZIP as separate derived files. The original location and sensor files stay byte-identical. Open the Files tab to preview or share the raw JSON/CSV.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private func qualityTint(_ quality: AltitudeFusionQuality) -> Color {
        switch quality {
        case .good: return Theme.success
        case .fair: return Theme.accent
        case .low: return Theme.danger
        }
    }
}
