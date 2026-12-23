import SwiftUI
import UIKit

// MARK: - Location tab

struct LocationTabView: View {
    let loaded: LoadedCapture

    private var samples: [LocationSample] { loaded.locationSamples }
    private var summary: LocationSummary? { loaded.manifest.summary.location }
    private var isPhoto: Bool { loaded.manifest.kind == .photo }
    private var photoPoint: LocationSample? { loaded.photoLocationPoint }

    var body: some View {
        let items = samples
        let base = items.first?.timestamp ?? Date()
        let xs = items.map { $0.timestamp.timeIntervalSince(base) }
        let distance = summary?.distanceMeters ?? 0
        let distanceValue = distance >= 1000 ? String(format: "%.2f", distance / 1000) : String(format: "%.1f", distance)
        let distanceUnit = distance >= 1000 ? "km" : "m"

        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(title: isPhoto ? "Photo location" : "GPS track", subtitle: "\(summary?.sampleCount ?? items.count) fixes in the capture data window")
            if loaded.locationDataOmitted {
                LargeCaptureDataNotice(
                    title: isPhoto ? "Photo location summary" : "GPS charts not loaded",
                    detail: "This is a long capture, so its location samples stay on disk to keep the viewer responsive. The manifest summary is shown below; open the Files tab to preview or share the raw JSON/CSV, or export the capture ZIP."
                )
                if let summary {
                    if isPhoto {
                        let point = summary.nearestLocation(to: loaded.manifest.window.shutter)
                        photoStatGrid(point: point, fixCount: summary.sampleCount)
                        SummaryCard(title: "Photo location", icon: "mappin.and.ellipse", tint: Theme.teal, rows: photoLocationRows(at: point, fixCount: summary.sampleCount))
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            StatTile(icon: "ruler", title: "DISTANCE", value: summary.distanceMeters >= 1000 ? String(format: "%.2f", summary.distanceMeters / 1000) : String(format: "%.1f", summary.distanceMeters), unit: summary.distanceMeters >= 1000 ? "km" : "m", tint: Theme.teal)
                            StatTile(icon: "speedometer", title: "MAX SPEED", value: String(format: "%.2f", summary.maxSpeedMetersPerSecond), unit: "m/s", tint: Theme.accent)
                            StatTile(icon: "arrow.right.circle.fill", title: "MEAN SPEED", value: String(format: "%.2f", summary.meanSpeedMetersPerSecond), unit: "m/s", tint: Theme.sky)
                            StatTile(icon: "mappin.and.ellipse", title: "FIXES", value: "\(summary.sampleCount)", tint: Theme.violet)
                        }
                        SummaryCard(title: "Track summary", icon: "map.fill", tint: Theme.teal, rows: trackRows(from: summary))
                    }
                }
            } else if items.isEmpty {
                EmptyStateView(
                    icon: "location.slash.fill",
                    title: "No GPS samples",
                    message: "The GPS toggle was on, but no location fixes were recorded in this capture window. Check Location permission and wait for a fix outdoors."
                )
            } else if isPhoto, let point = photoPoint {
                CaptureMapView(samples: [point], singlePoint: true)
                photoStatGrid(point: point, fixCount: items.count)
                SummaryCard(title: "Photo location", icon: "mappin.and.ellipse", tint: Theme.teal, rows: photoLocationRows(at: point, fixCount: items.count))
            } else {
                CaptureMapView(samples: items)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    StatTile(icon: "ruler", title: "DISTANCE", value: distanceValue, unit: distanceUnit, tint: Theme.teal)
                    StatTile(icon: "speedometer", title: "MAX SPEED", value: String(format: "%.2f", summary?.maxSpeedMetersPerSecond ?? 0), unit: "m/s", tint: Theme.accent)
                    StatTile(icon: "arrow.right.circle.fill", title: "MEAN SPEED", value: String(format: "%.2f", summary?.meanSpeedMetersPerSecond ?? 0), unit: "m/s", tint: Theme.sky)
                    StatTile(icon: "mappin.and.ellipse", title: "FIXES", value: "\(items.count)", tint: Theme.violet)
                }

                if items.count > 1 {
                    TelemetryChartCard(
                        title: "Altitude profile",
                        unit: "meters (MSL)",
                        series: ChartData.singleSeries(name: "Altitude", color: Theme.teal, x: xs, y: items.map { $0.altitude })
                    )
                    TelemetryChartCard(
                        title: "Ground speed",
                        unit: "m/s",
                        series: ChartData.singleSeries(name: "Speed", color: Theme.accent, x: xs, y: items.map { max(0, $0.speed) })
                    )
                }

                SummaryCard(title: "Track summary", icon: "map.fill", tint: Theme.teal, rows: trackRows(items: items))
            }
        }
    }

    private func photoStatGrid(point: LocationSample, fixCount: Int) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            StatTile(icon: "arrow.up.circle.fill", title: "ALTITUDE", value: String(format: "%.1f", point.altitude), unit: "m", tint: Theme.teal)
            StatTile(icon: "location.fill", title: "H ACCURACY", value: String(format: "%.1f", point.horizontalAccuracy), unit: "m", tint: Theme.accent)
            StatTile(icon: "location.circle.fill", title: "V ACCURACY", value: String(format: "%.1f", point.verticalAccuracy), unit: "m", tint: Theme.sky)
            StatTile(icon: "mappin.and.ellipse", title: "FIXES", value: "\(fixCount)", tint: Theme.violet)
        }
    }

    private func photoLocationRows(at point: LocationSample, fixCount: Int) -> [(String, String)] {
        var rows: [(String, String)] = [
            ("Coordinate", "\(AppFormat.coordinate(point.latitude, isLatitude: true)), \(AppFormat.coordinate(point.longitude, isLatitude: false))"),
            ("Altitude", String(format: "%.2f m", point.altitude)),
            ("Horizontal accuracy", String(format: "±%.1f m", point.horizontalAccuracy)),
            ("Vertical accuracy", String(format: "±%.1f m", point.verticalAccuracy)),
            ("Fix time (UTC)", DateCoding.iso8601String(from: point.timestamp)),
            ("Fixes in window", "\(fixCount)")
        ]
        if let floor = point.floor { rows.insert(("Floor", "\(floor)"), at: 2) }
        return rows
    }

    private func trackRows(from summary: LocationSummary) -> [(String, String)] {
        let first = summary.start
        let last = summary.end
        var rows: [(String, String)] = []
        rows.append(("Start coordinate", "\(AppFormat.coordinate(first.latitude, isLatitude: true)), \(AppFormat.coordinate(first.longitude, isLatitude: false))"))
        rows.append(("End coordinate", "\(AppFormat.coordinate(last.latitude, isLatitude: true)), \(AppFormat.coordinate(last.longitude, isLatitude: false))"))
        rows.append(("Distance", String(format: "%.3f m", summary.distanceMeters)))
        rows.append(("Latitude range", String(format: "%.6f … %.6f", summary.minLatitude, summary.maxLatitude)))
        rows.append(("Longitude range", String(format: "%.6f … %.6f", summary.minLongitude, summary.maxLongitude)))
        rows.append(("Mean speed", String(format: "%.2f m/s", summary.meanSpeedMetersPerSecond)))
        rows.append(("Max speed", String(format: "%.2f m/s", summary.maxSpeedMetersPerSecond)))
        return rows
    }

    private func trackRows(items: [LocationSample]) -> [(String, String)] {
        guard let first = items.first, let last = items.last else { return [] }
        var rows: [(String, String)] = []
        rows.append(("Start coordinate", "\(AppFormat.coordinate(first.latitude, isLatitude: true)), \(AppFormat.coordinate(first.longitude, isLatitude: false))"))
        rows.append(("End coordinate", "\(AppFormat.coordinate(last.latitude, isLatitude: true)), \(AppFormat.coordinate(last.longitude, isLatitude: false))"))
        rows.append(("Start altitude", String(format: "%.2f m", first.altitude)))
        rows.append(("End altitude", String(format: "%.2f m", last.altitude)))
        rows.append(("Start accuracy", String(format: "±%.1f m horiz · ±%.1f m vert", first.horizontalAccuracy, first.verticalAccuracy)))
        rows.append(("Speed (first / last)", String(format: "%.2f / %.2f m/s", max(0, first.speed), max(0, last.speed))))
        rows.append(("Course (first / last)", "\(Self.courseText(first.course)) / \(Self.courseText(last.course))"))
        rows.append(("First fix (UTC)", DateCoding.iso8601String(from: first.timestamp)))
        rows.append(("Last fix (UTC)", DateCoding.iso8601String(from: last.timestamp)))
        if let location = loaded.manifest.summary.location {
            rows.append(("Latitude range", String(format: "%.6f … %.6f", location.minLatitude, location.maxLatitude)))
            rows.append(("Longitude range", String(format: "%.6f … %.6f", location.minLongitude, location.maxLongitude)))
        }
        return rows
    }

    private static func courseText(_ course: Double) -> String {
        course >= 0 ? String(format: "%.1f°", course) : "—"
    }
}

// MARK: - Heading tab

struct HeadingTabView: View {
    let loaded: LoadedCapture
    @ObservedObject var playback: PlaybackClock

    private var orientations: [OrientationSample] { loaded.orientationSamples }
    private var headingSamples: [HeadingSample] { loaded.headingSamples }
    private var summary: OrientationSummary? { loaded.manifest.summary.orientation }

    private var finalHeading: Double {
        if let last = orientations.last {
            return last.trueHeadingDegrees ?? last.magneticHeadingDegrees ?? last.yawDegrees
        }
        if let last = headingSamples.last {
            return last.trueHeading ?? last.magneticHeading
        }
        return 0
    }

    private var finalOrientation: OrientationSample? { orientations.last }

    private var playbackSnapshot: PlaybackSnapshot? {
        guard loaded.manifest.kind == .video else { return nil }
        let snapshot = loaded.playbackSnapshot(at: playback.currentTime)
        return snapshot.hasAnyReading ? snapshot : nil
    }

    private var displayedHeading: Double {
        playbackSnapshot?.headingDegrees ?? finalHeading
    }

    private var displayedOrientation: OrientationSample? {
        playbackSnapshot?.orientation ?? finalOrientation
    }

    var body: some View {
        let ori = orientations
        let sum = summary

        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(
                title: "Orientation & bearing",
                subtitle: playbackSnapshot == nil ? "Compass heading, roll, pitch and physical posture" : "Compass heading, roll and pitch at the current video playback time"
            )

            if loaded.orientationDataOmitted {
                LargeCaptureDataNotice(
                    title: "Orientation charts not loaded",
                    detail: "This is a long capture, so its heading and attitude samples stay on disk to keep the viewer responsive. The manifest summary is shown below; open the Files tab to preview or share the raw data, or export the capture ZIP."
                )
                if let sum {
                    CompassDialView(heading: sum.endHeadingDegrees ?? 0)
                        .padding(.top, 4)
                    HStack(spacing: 8) {
                        AttitudeReadout(title: "ROLL", value: AppFormat.signed(sum.rollMeanDegrees, decimals: 1), unit: "°")
                        AttitudeReadout(title: "PITCH", value: AppFormat.fixed(sum.pitchMeanDegrees, decimals: 1), unit: "°")
                        AttitudeReadout(title: "POSTURE", value: sum.dominantPosture.displayName)
                    }
                    .frame(maxWidth: .infinity)
                    .cardStyle()
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        StatTile(icon: "arrow.triangle.turn.up.right.circle.fill", title: "HEADING TRAVEL", value: String(format: "%.0f", sum.headingTravelDegrees), unit: "°", tint: Theme.sky)
                        StatTile(icon: "rotate.3d", title: "ROLL SWING", value: String(format: "%.1f", sum.rollPeakToPeakDegrees), unit: "°", tint: Theme.accent)
                        StatTile(icon: "rotate.3d.fill", title: "PITCH SWING", value: String(format: "%.1f", sum.pitchPeakToPeakDegrees), unit: "°", tint: Theme.teal)
                        StatTile(icon: "number", title: "ATTITUDE SAMPLES", value: "\(sum.orientationSampleCount)", tint: Theme.violet)
                    }
                    SummaryCard(title: "Bearing summary", icon: "location.north.fill", tint: Theme.sky, rows: bearingRows)
                }
            } else if ori.isEmpty && headingSamples.isEmpty {
                EmptyStateView(
                    icon: "safari.fill",
                    title: "No orientation samples",
                    message: "The orientation toggle was on, but no compass or attitude readings were recorded in this capture window."
                )
            } else {
                VStack(spacing: 12) {
                    CompassDialView(heading: displayedHeading)
                        .padding(.top, 4)
                    HStack(spacing: 8) {
                        AttitudeReadout(title: "ROLL", value: AppFormat.signed(displayedOrientation?.rollDegrees ?? sum?.rollMeanDegrees ?? 0, decimals: 1), unit: "°")
                        AttitudeReadout(title: "PITCH", value: AppFormat.fixed(displayedOrientation?.pitchDegrees ?? sum?.pitchMeanDegrees ?? 0, decimals: 1), unit: "°")
                        AttitudeReadout(title: "POSTURE", value: (displayedOrientation?.posture ?? sum?.dominantPosture ?? .unknown).displayName)
                    }
                }
                .frame(maxWidth: .infinity)
                .cardStyle()

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    StatTile(icon: "arrow.triangle.turn.up.right.circle.fill", title: "HEADING TRAVEL", value: String(format: "%.0f", sum?.headingTravelDegrees ?? 0), unit: "°", tint: Theme.sky)
                    StatTile(icon: "rotate.3d", title: "ROLL SWING", value: String(format: "%.1f", sum?.rollPeakToPeakDegrees ?? 0), unit: "°", tint: Theme.accent)
                    StatTile(icon: "rotate.3d.fill", title: "PITCH SWING", value: String(format: "%.1f", sum?.pitchPeakToPeakDegrees ?? 0), unit: "°", tint: Theme.teal)
                    StatTile(icon: "number", title: "ATTITUDE SAMPLES", value: "\(ori.count)", tint: Theme.violet)
                }

                if ori.count > 1 {
                    let base = ori[0].timestamp
                    let xs = ori.map { $0.timestamp.timeIntervalSince(base) }
                    TelemetryChartCard(
                        title: "Roll & pitch",
                        unit: "degrees",
                        series: [
                            ChartData.series(name: "Roll", color: Theme.accent, x: xs, y: ori.map { $0.rollDegrees }),
                            ChartData.series(name: "Pitch", color: Theme.teal, x: xs, y: ori.map { $0.pitchDegrees })
                        ]
                    )
                }

                SummaryCard(title: "Bearing summary", icon: "location.north.fill", tint: Theme.sky, rows: bearingRows)
            }
        }
    }

    private var bearingRows: [(String, String)] {
        guard let sum = summary else { return [] }
        var rows: [(String, String)] = []
        rows.append(("Heading samples (CoreLocation)", "\(sum.headingSampleCount)"))
        rows.append(("Attitude samples (CoreMotion)", "\(sum.orientationSampleCount)"))
        rows.append(("Start heading", sum.startHeadingDegrees.map { String(format: "%.1f°", $0) } ?? "—"))
        rows.append(("End heading", sum.endHeadingDegrees.map { String(format: "%.1f°", $0) } ?? "—"))
        if let last = headingSamples.last {
            rows.append(("Final true heading", last.trueHeading.map { String(format: "%.1f°", $0) } ?? "—"))
            rows.append(("Final magnetic heading", String(format: "%.1f°", last.magneticHeading)))
            rows.append(("Heading accuracy", last.accuracy >= 0 ? String(format: "±%.1f°", last.accuracy) : "—"))
        } else if let last = orientations.last {
            rows.append(("Final true heading", last.trueHeadingDegrees.map { String(format: "%.1f°", $0) } ?? "—"))
            rows.append(("Final magnetic heading", last.magneticHeadingDegrees.map { String(format: "%.1f°", $0) } ?? "—"))
            rows.append(("Heading accuracy", last.headingAccuracyDegrees.map { String(format: "±%.1f°", $0) } ?? "—"))
        }
        rows.append(("Heading travel (unwrapped)", String(format: "%.1f°", sum.headingTravelDegrees)))
        rows.append(("Mean roll / pitch", String(format: "%+.2f° / %+.2f°", sum.rollMeanDegrees, sum.pitchMeanDegrees)))
        rows.append(("Roll peak-to-peak", String(format: "%.2f°", sum.rollPeakToPeakDegrees)))
        rows.append(("Pitch peak-to-peak", String(format: "%.2f°", sum.pitchPeakToPeakDegrees)))
        rows.append(("Dominant posture", sum.dominantPosture.displayName))
        return rows
    }
}

struct AttitudeReadout: View {
    let title: String
    let value: String
    var unit: String?

    var body: some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .tracking(1.1)
                .foregroundStyle(Theme.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surfaceAlt.opacity(0.8))
        )
    }
}

// MARK: - Motion tab

struct MotionTabView: View {
    let loaded: LoadedCapture

    private var samples: [SensorSample] { loaded.sensorSamples }
    private var summary: SensorSummary? { loaded.manifest.summary.sensors }

    var body: some View {
        let items = samples
        let sum = summary

        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(title: "Motion & environment", subtitle: "\(sum?.sampleCount ?? items.count) samples at \(AppFormat.fixed(sum?.effectiveSampleRateHz ?? 0, decimals: 1)) Hz effective rate")

            if loaded.sensorDataOmitted {
                LargeCaptureDataNotice(
                    title: "Motion charts not loaded",
                    detail: "This is a long capture, so its motion samples stay on disk to keep the viewer responsive. The manifest summary is shown below; open the Files tab to preview or share the raw JSON/CSV, or export the capture ZIP."
                )
                if let sum {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        StatTile(icon: "bolt.fill", title: "PEAK ACCEL", value: String(format: "%.3f", sum.accelerationMagnitudePeakG), unit: "g", tint: Theme.accent)
                        StatTile(icon: "waveform.path.ecg", title: "RMS ACCEL", value: String(format: "%.3f", sum.accelerationMagnitudeRMSG), unit: "g", tint: Theme.teal)
                        StatTile(icon: "arrow.triangle.2.circlepath", title: "PEAK ROTATION", value: String(format: "%.2f", sum.rotationRateMagnitudePeakRadS), unit: "rad/s", tint: Theme.sky)
                        StatTile(icon: "gyroscope", title: "MEAN FIELD", value: String(format: "%.1f", sum.magneticFieldMagnitudeMeanMicrotesla), unit: "µT", tint: Theme.violet)
                    }
                    SummaryCard(title: "Sensor summary", icon: "waveform.path.ecg", tint: Theme.violet, rows: sensorRows(sum: sum, items: items, displayedCount: sum.sampleCount))
                    SummaryCard(title: "Channel statistics", icon: "tablecells", tint: Theme.teal, rows: channelRows(sum: sum))
                }
            } else if items.isEmpty {
                EmptyStateView(
                    icon: "waveform.path.ecg",
                    title: "No sensor samples",
                    message: "The sensor toggle was on, but no motion samples were recorded in this capture window. CoreMotion may be unavailable on this device or simulator."
                )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    StatTile(icon: "bolt.fill", title: "PEAK ACCEL", value: String(format: "%.3f", sum?.accelerationMagnitudePeakG ?? 0), unit: "g", tint: Theme.accent)
                    StatTile(icon: "waveform.path.ecg", title: "RMS ACCEL", value: String(format: "%.3f", sum?.accelerationMagnitudeRMSG ?? 0), unit: "g", tint: Theme.teal)
                    StatTile(icon: "arrow.triangle.2.circlepath", title: "PEAK ROTATION", value: String(format: "%.2f", sum?.rotationRateMagnitudePeakRadS ?? 0), unit: "rad/s", tint: Theme.sky)
                    StatTile(icon: "gyroscope", title: "MEAN FIELD", value: String(format: "%.1f", sum?.magneticFieldMagnitudeMeanMicrotesla ?? 0), unit: "µT", tint: Theme.violet)
                }

                let base = items[0].timestamp
                let xs = items.map { $0.timestamp.timeIntervalSince(base) }

                TelemetryChartCard(
                    title: "User acceleration",
                    unit: "g (gravity removed)",
                    series: [
                        ChartData.series(name: "X", color: Theme.accent, x: xs, y: items.map { $0.userAccelerationXG }),
                        ChartData.series(name: "Y", color: Theme.teal, x: xs, y: items.map { $0.userAccelerationYG }),
                        ChartData.series(name: "Z", color: Theme.sky, x: xs, y: items.map { $0.userAccelerationZG })
                    ]
                )

                TelemetryChartCard(
                    title: "Rotation rate",
                    unit: "rad/s",
                    series: [
                        ChartData.series(name: "X", color: Theme.accent, x: xs, y: items.map { $0.rotationRateXRadS }),
                        ChartData.series(name: "Y", color: Theme.teal, x: xs, y: items.map { $0.rotationRateYRadS }),
                        ChartData.series(name: "Z", color: Theme.sky, x: xs, y: items.map { $0.rotationRateZRadS })
                    ]
                )

                TelemetryChartCard(
                    title: "Gravity vector",
                    unit: "g",
                    series: [
                        ChartData.series(name: "X", color: Theme.accent, x: xs, y: items.map { $0.gravityXG }),
                        ChartData.series(name: "Y", color: Theme.teal, x: xs, y: items.map { $0.gravityYG }),
                        ChartData.series(name: "Z", color: Theme.sky, x: xs, y: items.map { $0.gravityZG })
                    ]
                )

                TelemetryChartCard(
                    title: "Magnetic field",
                    unit: "microtesla (µT)",
                    series: [
                        ChartData.series(name: "X", color: Theme.accent, x: xs, y: items.map { $0.magneticFieldXMicrotesla }),
                        ChartData.series(name: "Y", color: Theme.teal, x: xs, y: items.map { $0.magneticFieldYMicrotesla }),
                        ChartData.series(name: "Z", color: Theme.sky, x: xs, y: items.map { $0.magneticFieldZMicrotesla })
                    ]
                )

                let pressurePoints = items.compactMap { sample -> (Double, Double)? in
                    guard let pressure = sample.pressureHectopascals else { return nil }
                    return (sample.timestamp.timeIntervalSince(base), pressure)
                }
                if pressurePoints.count > 1 {
                    TelemetryChartCard(
                        title: "Barometric pressure",
                        unit: "hPa",
                        series: ChartData.singleSeries(
                            name: "Pressure",
                            color: Theme.violet,
                            x: pressurePoints.map { $0.0 },
                            y: pressurePoints.map { $0.1 }
                        )
                    )
                }

                SummaryCard(title: "Sensor summary", icon: "waveform.path.ecg", tint: Theme.violet, rows: sensorRows(sum: sum, items: items))
                SummaryCard(title: "Channel statistics", icon: "tablecells", tint: Theme.teal, rows: channelRows(sum: sum))
            }
        }
    }

    private func sensorRows(sum: SensorSummary?, items: [SensorSample], displayedCount: Int? = nil) -> [(String, String)] {
        var rows: [(String, String)] = []
        rows.append(("Sample count", "\(displayedCount ?? items.count)"))
        if let sum {
            rows.append(("Duration (sensor span)", String(format: "%.3f s", sum.durationSeconds)))
            rows.append(("Effective sample rate", String(format: "%.2f Hz", sum.effectiveSampleRateHz)))
            rows.append(("Peak acceleration", String(format: "%.4f g", sum.accelerationMagnitudePeakG)))
            rows.append(("RMS acceleration", String(format: "%.4f g", sum.accelerationMagnitudeRMSG)))
            rows.append(("Peak rotation rate", String(format: "%.4f rad/s", sum.rotationRateMagnitudePeakRadS)))
            rows.append(("RMS rotation rate", String(format: "%.4f rad/s", sum.rotationRateMagnitudeRMSRadS)))
            rows.append(("Mean magnetic magnitude", String(format: "%.2f µT", sum.magneticFieldMagnitudeMeanMicrotesla)))
            if sum.pressureHectopascals.count > 0 {
                rows.append(("Pressure min / mean / max", String(format: "%.2f / %.2f / %.2f hPa", sum.pressureHectopascals.min, sum.pressureHectopascals.mean, sum.pressureHectopascals.max)))
            } else {
                rows.append(("Pressure", "Not available (no barometer data)"))
            }
            if sum.relativeAltitudeMeters.count > 0 {
                rows.append(("Relative altitude range", String(format: "%.2f … %.2f m", sum.relativeAltitudeMeters.min, sum.relativeAltitudeMeters.max)))
            }
        }
        if let accuracy = items.last?.magneticFieldAccuracy {
            let text: String
            switch accuracy {
            case 2: text = "High (calibrated)"
            case 1: text = "Medium"
            case 0: text = "Low"
            default: text = "Unknown"
            }
            rows.append(("Magnetometer accuracy (last)", text))
        }
        return rows
    }

    private func channelRows(sum: SensorSummary?) -> [(String, String)] {
        guard let sum else { return [] }
        return [
            ("User accel X (g)", Self.rangeText(sum.userAccelerationXG)),
            ("User accel Y (g)", Self.rangeText(sum.userAccelerationYG)),
            ("User accel Z (g)", Self.rangeText(sum.userAccelerationZG)),
            ("Gravity X (g)", Self.rangeText(sum.gravityXG, decimals: 4)),
            ("Gravity Y (g)", Self.rangeText(sum.gravityYG, decimals: 4)),
            ("Gravity Z (g)", Self.rangeText(sum.gravityZG, decimals: 4)),
            ("Gyro X (rad/s)", Self.rangeText(sum.rotationRateXRadS, decimals: 4)),
            ("Gyro Y (rad/s)", Self.rangeText(sum.rotationRateYRadS, decimals: 4)),
            ("Gyro Z (rad/s)", Self.rangeText(sum.rotationRateZRadS, decimals: 4)),
            ("Mag X (µT)", Self.rangeText(sum.magneticFieldXMicrotesla, decimals: 1)),
            ("Mag Y (µT)", Self.rangeText(sum.magneticFieldYMicrotesla, decimals: 1)),
            ("Mag Z (µT)", Self.rangeText(sum.magneticFieldZMicrotesla, decimals: 1))
        ]
    }

    private static func rangeText(_ stats: ChannelStats, decimals: Int = 3) -> String {
        guard stats.count > 0 else { return "—" }
        let format = "min %.\(decimals)f · max %.\(decimals)f · mean %.\(decimals)f"
        return String(format: format, stats.min, stats.max, stats.mean)
    }
}

struct LargeCaptureDataNotice: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.fill.badge.xmark")
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
            }
            Text(detail)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }
}
