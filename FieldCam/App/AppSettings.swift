import Foundation
import Combine

enum FlashSetting: String, CaseIterable, Codable {
    case auto
    case on
    case off

    var label: String {
        switch self {
        case .auto: return "Auto"
        case .on: return "On"
        case .off: return "Off"
        }
    }

    var icon: String {
        switch self {
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        }
    }

    var next: FlashSetting {
        switch self {
        case .auto: return .on
        case .on: return .off
        case .off: return .auto
        }
    }
}

/// User preferences persisted between launches. Video mode is intentionally NOT stored here:
/// the camera always launches in Photo mode (the default camera mode).
struct AppSettings: Codable, Equatable {
    var recordLocation: Bool = true
    var recordOrientation: Bool = true
    var recordSensors: Bool = true
    var sensorSampleRateHz: Double = 20
    var preRollSeconds: Double = 1.5
    var postRollSeconds: Double = 0.35
    var simulationEnabled: Bool = false
    var simulationConfig: SimulationConfig = SimulationConfig()
    var gridEnabled: Bool = true
    var timerSeconds: Int = 0
    var flashModeRaw: String = FlashSetting.auto.rawValue
    var showLiveHUD: Bool = true
    var hapticsEnabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case recordLocation, recordOrientation, recordSensors, sensorSampleRateHz
        case preRollSeconds, postRollSeconds, simulationEnabled, simulationConfig
        case gridEnabled, timerSeconds, flashModeRaw, showLiveHUD, hapticsEnabled
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recordLocation = try c.decodeIfPresent(Bool.self, forKey: .recordLocation) ?? true
        recordOrientation = try c.decodeIfPresent(Bool.self, forKey: .recordOrientation) ?? true
        recordSensors = try c.decodeIfPresent(Bool.self, forKey: .recordSensors) ?? true
        sensorSampleRateHz = try c.decodeIfPresent(Double.self, forKey: .sensorSampleRateHz) ?? 20
        preRollSeconds = try c.decodeIfPresent(Double.self, forKey: .preRollSeconds) ?? 1.5
        postRollSeconds = try c.decodeIfPresent(Double.self, forKey: .postRollSeconds) ?? 0.35
        simulationEnabled = try c.decodeIfPresent(Bool.self, forKey: .simulationEnabled) ?? false
        simulationConfig = try c.decodeIfPresent(SimulationConfig.self, forKey: .simulationConfig) ?? SimulationConfig()
        gridEnabled = try c.decodeIfPresent(Bool.self, forKey: .gridEnabled) ?? true
        timerSeconds = try c.decodeIfPresent(Int.self, forKey: .timerSeconds) ?? 0
        flashModeRaw = try c.decodeIfPresent(String.self, forKey: .flashModeRaw) ?? FlashSetting.auto.rawValue
        showLiveHUD = try c.decodeIfPresent(Bool.self, forKey: .showLiveHUD) ?? true
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
    }

    var flashSetting: FlashSetting {
        get { FlashSetting(rawValue: flashModeRaw) ?? .auto }
        set { flashModeRaw = newValue.rawValue }
    }

    /// Capture options derived from the current feature toggles. The caller decides the video mode;
    /// normal launches always begin with videoEnabled == false.
    func captureOptions(videoEnabled: Bool) -> CaptureOptions {
        CaptureOptions(
            recordLocation: recordLocation,
            recordOrientation: recordOrientation,
            recordSensors: recordSensors,
            videoEnabled: videoEnabled,
            sensorSampleRateHz: sensorSampleRateHz,
            preRollSeconds: preRollSeconds,
            postRollSeconds: postRollSeconds
        )
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let storageKey = "FieldCam.settings.v1"

    @Published var settings: AppSettings {
        didSet { persist() }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var loaded = AppSettings()
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            loaded = decoded
        }

        let environment = ProcessInfo.processInfo.environment
        let arguments = ProcessInfo.processInfo.arguments
        var changed = false
        if arguments.contains("-FieldCamSimulation") || environment["FIELDCAM_SIMULATION"] == "1" {
            loaded.simulationEnabled = true
            changed = true
        }
        #if DEBUG
        // Test-only launch channel: lets the simulator UI tests (and developers) choose the
        // deterministic sensor stream without editing persisted settings by hand.
        var simulated = loaded.simulationConfig
        var simulationOverridden = false
        if let raw = environment["FIELDCAM_SIM_SCENARIO"], let scenario = SimulationScenario(rawValue: raw) {
            simulated.scenario = scenario
            simulationOverridden = true
        }
        if let raw = environment["FIELDCAM_SIM_SEED"], let seed = UInt64(raw) {
            simulated.seed = seed
            simulationOverridden = true
        }
        if let raw = environment["FIELDCAM_SIM_RATE"], let rate = Double(raw), (1...100).contains(rate) {
            simulated.sampleRateHz = rate
            simulationOverridden = true
        }
        if let raw = environment["FIELDCAM_SIM_LAT"], let latitude = Double(raw), (-90...90).contains(latitude) {
            simulated.baseLatitude = latitude
            simulationOverridden = true
        }
        if let raw = environment["FIELDCAM_SIM_LON"], let longitude = Double(raw), (-180...180).contains(longitude) {
            simulated.baseLongitude = longitude
            simulationOverridden = true
        }
        if let raw = environment["FIELDCAM_SIM_NOISE"], let noise = Double(raw), (0...10).contains(noise) {
            simulated.noiseScale = noise
            simulationOverridden = true
        }
        if simulationOverridden {
            loaded.simulationConfig = simulated
            changed = true
        }
        #endif
        #if targetEnvironment(simulator)
        if environment["FIELDCAM_SIMULATION"] != "0" && !defaults.bool(forKey: "FieldCam.didAutoEnableSimulator") {
            loaded.simulationEnabled = true
            defaults.set(true, forKey: "FieldCam.didAutoEnableSimulator")
            changed = true
        }
        #endif
        self.settings = loaded
        if changed { persist() }
    }

    func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    func resetToDefaults() {
        var fresh = AppSettings()
        fresh.simulationEnabled = settings.simulationEnabled
        settings = fresh
    }
}
