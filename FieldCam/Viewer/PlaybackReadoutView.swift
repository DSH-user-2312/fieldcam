import SwiftUI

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