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

/// Light/dark preference for the library, data viewer and settings. The live camera viewfinder
/// keeps its dark overlay for contrast over the preview regardless of this setting.
enum AppAppearance: String, CaseIterable, Codable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// User-selectable video capture sizes. The real camera falls back to the closest supported format.
enum VideoResolution: String, CaseIterable, Codable, Identifiable {
    case hd720
    case hd1080
    case uhd4K

    var id: String { rawValue }
    var label: String {
        switch self {
        case .hd720: return "720p"
        case .hd1080: return "1080p"
        case .uhd4K: return "4K"
        }
    }

    var pixelWidth: Int {
        switch self {
        case .hd720: return 720
        case .hd1080: return 1080
        case .uhd4K: return 2160
        }
    }

    var pixelHeight: Int { pixelWidth * 16 / 9 }
}

enum VideoFrameRate: Int, CaseIterable, Codable, Identifiable {
    case fps24 = 24
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }
    var label: String { "\(rawValue) fps" }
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
    var gridEnabled: Bool = true
    var timerSeconds: Int = 0
    var flashModeRaw: String = FlashSetting.auto.rawValue
    var showLiveHUD: Bool = true
    /// Normalized top-left position of the movable HUD within its allowed camera-overlay region.
    var hudPositionX: Double = 0
    var hudPositionY: Double = 0
    var hapticsEnabled: Bool = true
    var appearance: AppAppearance = .system
    var videoResolution: VideoResolution = .hd1080
    var videoFrameRate: VideoFrameRate = .fps30
    /// Photo-mode long-exposure night mode (lower ISO for up to three seconds).
    var nightModeEnabled: Bool = false
    /// Opt-in GPS-independent walking/running speed estimate (Core Motion pedometer, coarse).
    var estimateSpeedWithoutGPS: Bool = false
    /// Opt-in LiDAR depth recording for video (supported back wide camera only).
    var recordLiDARDepth: Bool = false

    enum CodingKeys: String, CodingKey {
        case recordLocation, recordOrientation, recordSensors, sensorSampleRateHz
        case preRollSeconds, postRollSeconds
        case gridEnabled, timerSeconds, flashModeRaw, showLiveHUD, hapticsEnabled
        case hudPositionX, hudPositionY
        case appearance
        case videoResolution, videoFrameRate, nightModeEnabled
        case estimateSpeedWithoutGPS
        case recordLiDARDepth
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
        gridEnabled = try c.decodeIfPresent(Bool.self, forKey: .gridEnabled) ?? true
        timerSeconds = try c.decodeIfPresent(Int.self, forKey: .timerSeconds) ?? 0
        flashModeRaw = try c.decodeIfPresent(String.self, forKey: .flashModeRaw) ?? FlashSetting.auto.rawValue
        showLiveHUD = try c.decodeIfPresent(Bool.self, forKey: .showLiveHUD) ?? true
        hudPositionX = try c.decodeIfPresent(Double.self, forKey: .hudPositionX) ?? 0
        hudPositionY = try c.decodeIfPresent(Double.self, forKey: .hudPositionY) ?? 0
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .system
        videoResolution = try c.decodeIfPresent(VideoResolution.self, forKey: .videoResolution) ?? .hd1080
        videoFrameRate = try c.decodeIfPresent(VideoFrameRate.self, forKey: .videoFrameRate) ?? .fps30
        nightModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .nightModeEnabled) ?? false
        estimateSpeedWithoutGPS = try c.decodeIfPresent(Bool.self, forKey: .estimateSpeedWithoutGPS) ?? false
        recordLiDARDepth = try c.decodeIfPresent(Bool.self, forKey: .recordLiDARDepth) ?? false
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
            postRollSeconds: postRollSeconds,
            recordLiDARDepth: recordLiDARDepth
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
        self.settings = loaded
    }

    func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    func resetToDefaults() {
        settings = AppSettings()
    }
}
