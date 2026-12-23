import SwiftUI
import MapKit

/// A live readout of the telemetry nearest the current video frame.
struct PlaybackReadoutCard: View {
    let loaded: LoadedCapture
    @ObservedObject var playback: PlaybackClock

    private var snapshot: PlaybackSnapshot { loaded.playbackSnapshot(at: playback.currentTime) }

    var body: some View {
        let current = snapshot
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PLAYBACK READINGS")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(1.1)
                        .foregroundStyle(Theme.accent)
                    Text(playback.isPlaying ? "Following the video at \(String(format: "%.1f", playback.nominalFrameRate)) fps" : "Paused at the current video frame")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 4)
                Text(AppFormat.clock(playback.currentTime))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.sky)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.surfaceAlt, in: Capsule())
            }

            if current.hasAnyReading {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    PlaybackValueTile(title: "HEADING", value: headingValue(snapshot), unit: current.headingDegrees == nil ? nil : "°", tint: Theme.sky)
                    PlaybackValueTile(title: "ROLL", value: signedValue(current.orientation?.rollDegrees), unit: current.orientation == nil ? nil : "°", tint: Theme.accent)
                    PlaybackValueTile(title: "PITCH", value: fixedValue(current.orientation?.pitchDegrees), unit: current.orientation == nil ? nil : "°", tint: Theme.teal)
                    PlaybackValueTile(title: "POSTURE", value: current.orientation?.posture.displayName ?? "—", tint: Theme.violet)
                    PlaybackValueTile(title: "SPEED", value: speedValue(snapshot), unit: current.speedMetersPerSecond == nil ? nil : "m/s", tint: Theme.accent)
                    PlaybackValueTile(title: "ALTITUDE", value: altitudeValue(snapshot), unit: current.location == nil ? nil : "m", tint: Theme.teal)
                    PlaybackValueTile(title: "ACCEL", value: magnitude(current.sensor?.userAccelerationMagnitudeG), unit: current.sensor == nil ? nil : "g", tint: Theme.accent)
                    PlaybackValueTile(title: "ROTATION", value: magnitude(current.sensor?.rotationRateMagnitudeRadS), unit: current.sensor == nil ? nil : "rad/s", tint: Theme.sky)
                }
                Text("Readings use the nearest recorded sample; the clock is driven at the video frame rate.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if loaded.locationDataOmitted || loaded.orientationDataOmitted || loaded.sensorDataOmitted {
                Text("Playback readings are not loaded for this long capture. The raw data remains available in the Files tab.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No sensor samples were recorded for this video.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            if let analysis = playback.audioSpectrum, let frame = analysis.frame(at: playback.currentTime) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.teal)
                        Text("AUDIO SPECTRUM")
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 4)
                        Text("FFT · \(analysis.bandCount) BANDS · MIC")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    AudioSpectrumBars(levels: frame.levels)
                }
                .padding(.top, 2)
            }

            if let location = current.location {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.teal)
                        Text("GPS TRACKER · CURRENT FRAME")
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 4)
                        Text("\(AppFormat.coordinate(location.latitude, isLatitude: true)), \(AppFormat.coordinate(location.longitude, isLatitude: false))")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    PlaybackLocationMap(track: loaded.locationSamples, current: location)
                }
                .padding(.top, 2)
            }
        }
        .cardStyle()
    }

    private func headingValue(_ snapshot: PlaybackSnapshot) -> String {
        guard let value = snapshot.headingDegrees else { return "—" }
        return String(format: "%.0f", CompassDialView.normalized(value))
    }

    private func signedValue(_ value: Double?) -> String {
        guard let value else { return "—" }
        return AppFormat.signed(value, decimals: 1)
    }

    private func fixedValue(_ value: Double?) -> String {
        guard let value else { return "—" }
        return AppFormat.fixed(value, decimals: 1)
    }

    private func speedValue(_ snapshot: PlaybackSnapshot) -> String {
        guard let value = snapshot.speedMetersPerSecond else { return "—" }
        return String(format: "%.2f", value)
    }

    private func altitudeValue(_ snapshot: PlaybackSnapshot) -> String {
        guard let value = snapshot.location?.altitude else { return "—" }
        return String(format: "%.1f", value)
    }

    private func magnitude(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.2f", value)
    }
}



/// Shows the whole GPS track and a pin at the location recorded for the current playback frame.
struct PlaybackLocationMap: View {
    let track: [LocationSample]
    let current: LocationSample

    private var region: MKCoordinateRegion { CaptureMapView.region(for: track.isEmpty ? [current] : track) }

    var body: some View {
        Map(initialPosition: .region(region), interactionModes: [.pan, .zoom]) {
            if track.count >= 2 {
                MapPolyline(coordinates: track.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                })
                .stroke(Theme.teal, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            Annotation("Current frame", coordinate: CLLocationCoordinate2D(latitude: current.latitude, longitude: current.longitude), anchor: .center) {
                MapPhotoBadge()
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("GPS tracker for the current video frame")
        .accessibilityValue("\(AppFormat.coordinate(current.latitude, isLatitude: true)), \(AppFormat.coordinate(current.longitude, isLatitude: false))")
    }
}

/// Fine 64-band logarithmic spectrum bars for one short-time FFT frame. Canvas keeps the
/// per-frame redraw cheap enough to follow video playback.
struct AudioSpectrumBars: View {
    let levels: [Float]
    var tint: Color = Theme.teal

    var body: some View {
        Canvas { context, size in
            let count = levels.count
            guard count > 0, size.width > 0, size.height > 0 else { return }
            let gap: CGFloat = count > 32 ? 1 : 2
            let barWidth = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let minimumHeight: CGFloat = 2
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [tint, tint.opacity(0.45)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
            for index in 0..<count {
                let level = CGFloat(max(0, min(1, levels[index])))
                let height = minimumHeight + (size.height - minimumHeight) * level
                let rect = CGRect(
                    x: CGFloat(index) * (barWidth + gap),
                    y: size.height - height,
                    width: barWidth, height: height
                )
                context.fill(Path(roundedRect: rect, cornerRadius: min(barWidth, height) / 2), with: shading)
            }
        }
        .frame(height: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Audio spectrum")
    }
}

private struct PlaybackValueTile: View {
    let title: String
    let value: String
    var unit: String? = nil
    let tint: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                .tracking(0.7)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                if let unit {
                    Text(unit)
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.surfaceAlt.opacity(0.8))
        )
    }
}