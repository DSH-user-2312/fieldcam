import SwiftUI
import UIKit

@MainActor
final class SimulationLabModel: ObservableObject {
    @Published var isGenerating = false
    @Published var progress: Double = 0
    @Published var statusText = ""
    @Published var lastRecord: CaptureRecord?
    @Published var errorMessage: String?

    func generateVideo(config: SimulationConfig, baseOptions: CaptureOptions, library: LibraryStore) async {
        guard !isGenerating else { return }
        isGenerating = true
        errorMessage = nil
        lastRecord = nil
        progress = 0
        statusText = "Generating simulated sensors and rendering video frames…"
        defer { isGenerating = false }

        let sim = SensorSimulator(config: config)
        let duration: TimeInterval = 4.0
        let startDate = Date()
        let clip = sim.sampleClip(recordStart: 0, recordEnd: duration, options: baseOptions, startDate: startDate)
        let windowStart = startDate.addingTimeInterval(-baseOptions.preRollSeconds)
        let windowEnd = startDate.addingTimeInterval(duration + baseOptions.postRollSeconds)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("FieldCam-Lab-\(UUID().uuidString).mp4")

        do {
            let data = try await SimulatedSceneRenderer.renderVideo(
                to: tempURL,
                duration: duration,
                fps: 15,
                size: CGSize(width: 480, height: 854),
                startDate: startDate,
                startElapsed: 0,
                zoom: 1.0,
                position: .back,
                exposureBias: 0,
                latitude: config.baseLatitude,
                longitude: config.baseLongitude,
                progress: { [weak self] value in
                    Task { @MainActor [weak self] in
                        self?.progress = value * 0.85
                    }
                }
            )
            try? FileManager.default.removeItem(at: tempURL)
            progress = 0.9
            statusText = "Packaging video, sensor CSVs and manifest into ZIP…"

            let thumbnail = SimulatedSceneRenderer.thumbnailJPEG(
                elapsed: 0.4,
                zoom: 1.0,
                position: .back,
                timestamp: startDate.addingTimeInterval(0.4),
                latitude: config.baseLatitude,
                longitude: config.baseLongitude
            )
            let camera = CameraInfo(position: "back", lens: "wide", zoomFactor: 1.0, flashMode: "off", hasAudio: false, resolution: "480x854")
            var options = baseOptions
            options.videoEnabled = true
            options.sensorSampleRateHz = config.sampleRateHz
            let draft = CaptureDraft(
                title: "Simulation Lab · \(config.scenario.displayName) · \(Int(duration))s video",
                createdAt: startDate.addingTimeInterval(duration),
                kind: .video,
                source: .simulated,
                options: options,
                window: CaptureWindow(start: windowStart, shutter: startDate, end: windowEnd),
                mediaFileName: "video.mp4",
                mediaContentType: "video/mp4",
                mediaData: data,
                mediaDurationSeconds: duration,
                mediaPixelWidth: 480,
                mediaPixelHeight: 854,
                thumbnailJPEG: thumbnail,
                camera: camera,
                device: .simulatedLab,
                simulation: sim.simulationInfo,
                notes: "Generated in Simulation Lab from the deterministic simulated sensor feed.",
                samples: clip
            )
            let record = try await library.save(draft: draft)
            progress = 1.0
            statusText = "Saved"
            lastRecord = record
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            errorMessage = error.localizedDescription
        }
    }

    func generatePhoto(config: SimulationConfig, baseOptions: CaptureOptions, library: LibraryStore) async {
        guard !isGenerating else { return }
        isGenerating = true
        errorMessage = nil
        lastRecord = nil
        progress = 0.1
        statusText = "Generating simulated sensors and rendering photo…"
        defer { isGenerating = false }

        let sim = SensorSimulator(config: config)
        let baseDate = Date()
        let shutterOffset: TimeInterval = 1.0
        let shutter = baseDate.addingTimeInterval(shutterOffset)
        let windowStart = shutter.addingTimeInterval(-baseOptions.preRollSeconds)
        let windowEnd = shutter.addingTimeInterval(baseOptions.postRollSeconds)
        let clip = sim.sampleClip(from: max(0, shutterOffset - baseOptions.preRollSeconds), to: shutterOffset + baseOptions.postRollSeconds, startDate: baseDate)

        let photoData = SimulatedSceneRenderer.photoJPEG(
            elapsed: shutterOffset,
            zoom: 1.0,
            position: .back,
            timestamp: shutter,
            exposureBias: 0,
            latitude: config.baseLatitude,
            longitude: config.baseLongitude
        ) ?? Data()
        let thumbnail = SimulatedSceneRenderer.thumbnailJPEG(
            elapsed: shutterOffset,
            zoom: 1.0,
            position: .back,
            timestamp: shutter,
            latitude: config.baseLatitude,
            longitude: config.baseLongitude
        )
        progress = 0.6
        statusText = "Packaging photo, sensor CSVs and manifest into ZIP…"

        let camera = CameraInfo(position: "back", lens: "wide", zoomFactor: 1.0, flashMode: "off", hasAudio: false, resolution: "1200x1600")
        var options = baseOptions
        options.videoEnabled = false
        options.sensorSampleRateHz = config.sampleRateHz
        let draft = CaptureDraft(
            title: "Simulation Lab · \(config.scenario.displayName) · photo",
            createdAt: shutter,
            kind: .photo,
            source: .simulated,
            options: options,
            window: CaptureWindow(start: windowStart, shutter: shutter, end: windowEnd),
            mediaFileName: "photo.jpg",
            mediaContentType: "image/jpeg",
            mediaData: photoData,
            mediaPixelWidth: 1200,
            mediaPixelHeight: 1600,
            thumbnailJPEG: thumbnail,
            camera: camera,
            device: .simulatedLab,
            simulation: sim.simulationInfo,
            notes: "Generated in Simulation Lab from the deterministic simulated sensor feed.",
            samples: clip
        )
        do {
            let record = try await library.save(draft: draft)
            progress = 1.0
            statusText = "Saved"
            lastRecord = record
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct SimulationLabView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var library: LibraryStore
    @StateObject private var generator = SimulationLabModel()

    @State private var liveStart = Date()
    @State private var liveNow = Date()

    private var config: SimulationConfig { settingsStore.settings.simulationConfig }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                liveFeedCard
                scenarioCard
                parametersCard
                generateCard
                explanationCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 36)
        }
        .background(Theme.screenGradient.ignoresSafeArea())
        .navigationTitle("Simulation Lab")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: config) { _, _ in
            liveStart = Date()
            liveNow = Date()
        }
        .task {
            liveStart = Date()
            while !Task.isCancelled {
                liveNow = Date()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    // MARK: Live feed

    private var liveFeedCard: some View {
        let sim = SensorSimulator(config: config)
        let elapsed = max(0, liveNow.timeIntervalSince(liveStart))
        let reading = sim.reading(atElapsed: elapsed, startDate: liveStart)
        let heading = reading.heading.trueHeading ?? reading.heading.magneticHeading
        let posture = reading.orientation.posture.displayName
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LIVE SIMULATED SENSOR FEED")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(1.4)
                        .foregroundStyle(Theme.accent)
                    Text("\(config.scenario.displayName) · seed \(config.seed)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Text("T+\(AppFormat.clock(elapsed))")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Theme.surfaceAlt, in: Capsule())
            }

            LazyVGrid(columns: columns, spacing: 8) {
                SimCell(title: "LATITUDE", value: String(format: "%.5f", reading.location.latitude), unit: "°", tint: Theme.teal)
                SimCell(title: "LONGITUDE", value: String(format: "%.5f", reading.location.longitude), unit: "°", tint: Theme.teal)
                SimCell(title: "ALTITUDE", value: String(format: "%.1f", reading.location.altitude), unit: "m", tint: Theme.teal)
                SimCell(title: "SPEED", value: String(format: "%.2f", reading.location.speed), unit: "m/s", tint: Theme.accent)
                SimCell(title: "TRUE HEADING", value: String(format: "%.0f", heading), unit: "°", tint: Theme.sky)
                SimCell(title: "ACCEL |a|", value: String(format: "%.3f", reading.sensor.userAccelerationMagnitudeG), unit: "g", tint: Theme.violet)
                SimCell(title: "ROLL", value: AppFormat.signed(reading.orientation.rollDegrees, decimals: 1), unit: "°", tint: Theme.sky)
                SimCell(title: "PITCH", value: String(format: "%.1f", reading.orientation.pitchDegrees), unit: "°", tint: Theme.sky)
                SimCell(title: "PRESSURE", value: String(format: "%.1f", reading.sensor.pressureHectopascals ?? 0), unit: "hPa", tint: Theme.violet)
                SimCell(title: "GYRO Z", value: String(format: "%+.2f", reading.sensor.rotationRateZRadS), unit: "rad/s", tint: Theme.accent)
                SimCell(title: "MAG FIELD", value: String(format: "%.1f", reading.sensor.magneticFieldMagnitudeMicrotesla), unit: "µT", tint: Theme.violet)
                SimCell(title: "POSTURE", value: posture, unit: nil, tint: Theme.teal)
            }

            Text(config.scenario.summary)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.cardGradient)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.accent.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: Scenario

    private var scenarioCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Scenario", subtitle: "Pick the motion pattern the simulator generates around the base coordinate.")
            ForEach(SimulationScenario.allCases) { scenario in
                let selected = config.scenario == scenario
                Button {
                    settingsStore.settings.simulationConfig.scenario = scenario
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        IconTile(systemName: icon(for: scenario), tint: selected ? Theme.accent : Theme.textSecondary, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(scenario.displayName)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                            Text(scenario.summary)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(selected ? Theme.accent.opacity(0.10) : Theme.surfaceAlt.opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(selected ? Theme.accent.opacity(0.5) : Theme.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .cardStyle()
    }

    private func icon(for scenario: SimulationScenario) -> String {
        switch scenario {
        case .walk: return "figure.walk"
        case .drive: return "car.fill"
        case .still: return "hand.raised.fill"
        }
    }

    // MARK: Parameters

    private var parametersCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "Generator parameters", subtitle: "Every change restarts the live feed with the new deterministic generator.")

            HStack(spacing: 10) {
                stepButton(systemName: "minus") {
                    settingsStore.settings.simulationConfig.seed = config.seed > 0 ? config.seed - 1 : 0
                }
                VStack(spacing: 2) {
                    Text("SEED")
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(Theme.textTertiary)
                    Text(String(config.seed))
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                stepButton(systemName: "plus") {
                    settingsStore.settings.simulationConfig.seed = config.seed &+ 1
                }
                Button {
                    settingsStore.settings.simulationConfig.seed = UInt64.random(in: 1...9_999_999)
                } label: {
                    Image(systemName: "dice.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 38, height: 38)
                        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Randomize seed")
            }

            HStack(spacing: 10) {
                coordinateStepper(title: "BASE LATITUDE", value: String(format: "%.4f°", config.baseLatitude), tint: Theme.teal) {
                    settingsStore.settings.simulationConfig.baseLatitude = max(-90.0, min(90.0, config.baseLatitude - 0.001))
                } onPlus: {
                    settingsStore.settings.simulationConfig.baseLatitude = max(-90.0, min(90.0, config.baseLatitude + 0.001))
                }
                coordinateStepper(title: "BASE LONGITUDE", value: String(format: "%.4f°", config.baseLongitude), tint: Theme.teal) {
                    settingsStore.settings.simulationConfig.baseLongitude = max(-180.0, min(180.0, config.baseLongitude - 0.001))
                } onPlus: {
                    settingsStore.settings.simulationConfig.baseLongitude = max(-180.0, min(180.0, config.baseLongitude + 0.001))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Noise scale")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(String(format: "%.1f×", config.noiseScale))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.violet)
                }
                Slider(
                    value: Binding(
                        get: { settingsStore.settings.simulationConfig.noiseScale },
                        set: { settingsStore.settings.simulationConfig.noiseScale = (($0 * 10).rounded() / 10) }
                    ),
                    in: 0.0...2.0,
                    step: 0.1
                )
                .tint(Theme.violet)
                Text("Scales sensor noise only; motion and GPS paths are seed-deterministic.")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Sample rate")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                ChipSelector(
                    options: [ChipOption(value: 10.0, label: "10 Hz"), ChipOption(value: 20.0, label: "20 Hz"), ChipOption(value: 50.0, label: "50 Hz")],
                    selection: Binding(
                        get: { settingsStore.settings.simulationConfig.sampleRateHz },
                        set: { settingsStore.settings.simulationConfig.sampleRateHz = $0 }
                    )
                )
            }

            Button {
                settingsStore.settings.simulationConfig = SimulationConfig()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                    Text("Reset generator")
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.surfaceAlt, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .cardStyle()
    }

    private func stepButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func coordinateStepper(title: String, value: String, tint: Color, onMinus: @escaping () -> Void, onPlus: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .tracking(1.1)
                .foregroundStyle(Theme.textTertiary)
            HStack(spacing: 4) {
                Button(action: onMinus) {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 34)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                Text(value)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                Button(action: onPlus) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 34)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(5)
            .background(Theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: Generate

    private var generateCard: some View {
        let settings = settingsStore.settings
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Run a test capture", subtitle: "Feeds simulated sensors through the real ZIP pipeline and adds the result to your library.")
            HStack(spacing: 6) {
                TagPill(text: "GPS \(settings.recordLocation ? "ON" : "OFF")", icon: "location.fill", tint: settings.recordLocation ? Theme.teal : Theme.textTertiary)
                TagPill(text: "HEADING \(settings.recordOrientation ? "ON" : "OFF")", icon: "location.north.fill", tint: settings.recordOrientation ? Theme.sky : Theme.textTertiary)
                TagPill(text: "SENSORS \(settings.recordSensors ? "ON" : "OFF")", icon: "waveform.path.ecg", tint: settings.recordSensors ? Theme.violet : Theme.textTertiary)
            }
            if !settings.recordLocation && !settings.recordOrientation && !settings.recordSensors {
                Text("All data toggles are currently off, so test captures will contain media only. Turn on GPS, Heading or Sensors in Settings to include data.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if generator.isGenerating {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: max(0, min(1, generator.progress)))
                        .tint(Theme.accent)
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.accent).scaleEffect(0.75)
                        Text(generator.statusText)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text("\(Int(generator.progress * 100))%")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .padding(12)
                .background(Theme.surfaceAlt.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                PrimaryActionButton(title: "Generate 4 s Test Video", icon: "video.fill", disabled: library.isSaving) {
                    generate(kind: .video)
                }
                SecondaryActionButton(title: "Generate Test Photo", icon: "photo.fill", tint: Theme.teal, disabled: library.isSaving) {
                    generate(kind: .photo)
                }
            }

            if let error = generator.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
                    Text(error)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(Theme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if let record = generator.lastRecord {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        IconTile(systemName: "checkmark.seal.fill", tint: Theme.success, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Test capture saved")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text(record.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) {
                        TagPill(text: AppFormat.bytes(record.zipByteSize), icon: "shippingbox.fill", tint: Theme.accent)
                        TagPill(text: "\(record.sampleCounts.locations) GPS", icon: "location.fill", tint: Theme.teal)
                        TagPill(text: "\(record.sampleCounts.sensors) sensor", icon: "waveform.path.ecg", tint: Theme.violet)
                    }
                    Text("The capture is stored as a ZIP archive. Open it to inspect the simulated GPS, bearing and motion data, or save the video to Photos.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    NavigationLink {
                        CaptureDetailView(record: record)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 13, weight: .bold))
                            Text("View recorded data")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(Theme.success.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.success.opacity(0.25), lineWidth: 1))
            }
        }
        .cardStyle()
    }

    private var explanationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "How simulator testing works")
            explanationLine("1", "SensorSimulator generates GPS, heading, attitude and motion samples deterministically from the scenario, seed, base coordinate and sample rate.")
            explanationLine("2", "The live feed above calls the same simulator the camera and Lab captures use, so the numbers you see are the numbers that get saved.")
            explanationLine("3", "Generated media, CSV/JSON data, manifest and README are written into a compressed ZIP using the same CaptureBuilder and CaptureLibrary code paths as real captures.")
            explanationLine("4", "Simulated captures are labelled “SIMULATED” in the manifest, README, library cards and viewer so they can never be mistaken for hardware measurements.")
        }
        .cardStyle()
    }

    private func explanationLine(_ index: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(Color(hex: 0x1A1200))
                .frame(width: 20, height: 20)
                .background(Theme.accent, in: Circle())
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func generate(kind: CaptureKind) {
        let settings = settingsStore.settings
        let options = CaptureOptions(
            recordLocation: settings.recordLocation,
            recordOrientation: settings.recordOrientation,
            recordSensors: settings.recordSensors,
            videoEnabled: kind == .video,
            sensorSampleRateHz: settings.simulationConfig.sampleRateHz,
            preRollSeconds: settings.preRollSeconds,
            postRollSeconds: settings.postRollSeconds
        )
        let currentConfig = config
        Task {
            if kind == .video {
                await generator.generateVideo(config: currentConfig, baseOptions: options, library: library)
            } else {
                await generator.generatePhoto(config: currentConfig, baseOptions: options, library: library)
            }
            if generator.lastRecord != nil {
                app.showToast("Simulated \(kind == .video ? "video" : "photo") capture saved as ZIP", style: .success, icon: kind == .video ? "video.fill" : "photo.fill")
            }
        }
    }
}

struct SimCell: View {
    let title: String
    let value: String
    let unit: String?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 8, weight: .heavy, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(tint.opacity(0.9))
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                if let unit {
                    Text(unit)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(Theme.surfaceAlt.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
