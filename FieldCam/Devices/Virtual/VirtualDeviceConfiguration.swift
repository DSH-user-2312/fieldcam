import Foundation

/// Deterministic configuration for the separate virtual-device target.
/// Only the FieldCamVirtualDevice app reads these launch-environment values; the production
/// FieldCam app has no simulation mode or test-channel parsing.
struct VirtualDeviceConfiguration {
    static let shared = VirtualDeviceConfiguration()

    let simulation: SimulationConfig
    let bootDate: Date

    init(environment: [String: String] = ProcessInfo.processInfo.environment, bootDate: Date = Date()) {
        var config = SimulationConfig()
        if let raw = environment["FIELDCAM_VDEV_SCENARIO"], let scenario = SimulationScenario(rawValue: raw) {
            config.scenario = scenario
        }
        if let raw = environment["FIELDCAM_VDEV_SEED"], let seed = UInt64(raw) {
            config.seed = seed
        }
        if let raw = environment["FIELDCAM_VDEV_RATE"], let rate = Double(raw), (1...100).contains(rate) {
            config.sampleRateHz = rate
        }
        if let raw = environment["FIELDCAM_VDEV_LAT"], let latitude = Double(raw), (-90...90).contains(latitude) {
            config.baseLatitude = latitude
        }
        if let raw = environment["FIELDCAM_VDEV_LON"], let longitude = Double(raw), (-180...180).contains(longitude) {
            config.baseLongitude = longitude
        }
        if let raw = environment["FIELDCAM_VDEV_NOISE"], let noise = Double(raw), (0...10).contains(noise) {
            config.noiseScale = noise
        }
        if !config.sampleRateHz.isFinite { config.sampleRateHz = 20 }
        config.sampleRateHz = min(max(config.sampleRateHz, 1), 100)
        if !config.noiseScale.isFinite || config.noiseScale < 0 { config.noiseScale = 0 }
        self.simulation = config
        self.bootDate = bootDate
    }

    var simulationInfo: SimulationInfo { SimulationInfo(config: simulation) }

    var elapsedSinceBoot: TimeInterval { max(0, Date().timeIntervalSince(bootDate)) }
}
